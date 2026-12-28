const crypto = require("crypto");
const { setGlobalOptions } = require("firebase-functions");
const { onRequest } = require("firebase-functions/v2/https");
const { onDocumentCreated, onDocumentUpdated } = require("firebase-functions/v2/firestore");
const { onSchedule } = require("firebase-functions/v2/scheduler");
const { defineSecret } = require("firebase-functions/params");
const logger = require("firebase-functions/logger");
const admin = require("firebase-admin");

const resendApiKey = defineSecret("RESEND_API_KEY");

admin.initializeApp();

// Global Cloud Functions configuration
setGlobalOptions({ maxInstances: 10 });

/**
 * Helper to retrieve all active FCM tokens for a user and send multicast push notification.
 * Cleans up invalid/expired tokens automatically and respects user notification preferences.
 */
async function sendPushToUser(recipientId, { title, body, data = {} }, category = null) {
  if (!recipientId) return;

  const resolvedBody = (body || "").toString().trim();
  if (!resolvedBody) {
    logger.info(`Skipping push notification with empty body for users/${recipientId}`);
    return;
  }

  const db = admin.firestore();
  const userSnap = await db.doc(`users/${recipientId}`).get();

  if (!userSnap.exists) {
    logger.warn(`Recipient document users/${recipientId} not found`);
    return;
  }

  const userData = userSnap.data() || {};

  // Check user notification preferences
  const notifPrefs = userData.notification_preferences || {};
  if (category) {
    if (userData[`notif_${category}_enabled`] === false || notifPrefs[category] === false) {
      logger.info(`Recipient users/${recipientId} has disabled notifications for category: ${category}`);
      return;
    }
  }

  let tokens = [];

  if (userData.fcmToken && typeof userData.fcmToken === "string" && userData.fcmToken.trim().length > 0) {
    tokens = [userData.fcmToken.trim()];
  } else if (Array.isArray(userData.fcmTokens) && userData.fcmTokens.length > 0) {
    const valid = userData.fcmTokens.filter((t) => typeof t === "string" && t.trim().length > 0);
    if (valid.length > 0) {
      tokens = [valid[valid.length - 1].trim()];
    }
  }

  if (tokens.length === 0) {
    logger.info(`Recipient users/${recipientId} has no registered FCM tokens`);
    return;
  }

  // Convert all data values to strings (FCM requirement)
  const stringifiedData = {};
  for (const [key, value] of Object.entries(data)) {
    if (value !== null && value !== undefined) {
      stringifiedData[key] = typeof value === "object" ? JSON.stringify(value) : String(value);
    }
  }
  stringifiedData.click_action = "FLUTTER_NOTIFICATION_CLICK";
  stringifiedData.title = title || "";
  stringifiedData.body = resolvedBody || "";

  const isChat = category === "chat" || stringifiedData.type === "chat";

  // Compute a deterministic collapse key / notification tag so devices deduplicate multiple deliveries
  const collapseTag = (isChat && stringifiedData.chatId)
    ? `chat_${stringifiedData.chatId}`
    : (stringifiedData.messageId ||
      stringifiedData.waveId ||
      stringifiedData.followDocId ||
      stringifiedData.notificationId ||
      (stringifiedData.type ? `${stringifiedData.type}` : "utopia_general"));

  const message = {
    tokens,
    ...(!isChat ? {
      notification: {
        title,
        body: resolvedBody,
      },
    } : {}),
    data: stringifiedData,
    android: {
      priority: "high",
      collapseKey: collapseTag,
      ...(!isChat ? {
        notification: {
          channelId: "utopia_high_importance_v3",
          priority: "high",
          defaultSound: true,
          defaultVibrateTimings: true,
          icon: "ic_notification",
          tag: collapseTag,
        },
      } : {}),
    },
    apns: {
      headers: {
        "apns-collapse-id": collapseTag,
      },
      payload: {
        aps: {
          alert: {
            title,
            body: resolvedBody,
          },
          sound: "default",
          badge: 1,
        },
      },
    },
  };

  try {
    const response = await admin.messaging().sendEachForMulticast(message);
    logger.info(`Push notification sent to users/${recipientId} (${category || "general"})`, {
      successCount: response.successCount,
      failureCount: response.failureCount,
    });

    // Cleanup stale tokens if any failed
    if (response.failureCount > 0) {
      const tokensToRemove = [];
      response.responses.forEach((resp, idx) => {
        if (!resp.success) {
          const error = resp.error;
          if (
            error.code === "messaging/invalid-registration-token" ||
            error.code === "messaging/registration-token-not-registered"
          ) {
            tokensToRemove.push(tokens[idx]);
          }
        }
      });

      if (tokensToRemove.length > 0) {
        logger.info(`Removing ${tokensToRemove.length} expired FCM tokens for users/${recipientId}`);
        await db.doc(`users/${recipientId}`).update({
          fcmTokens: admin.firestore.FieldValue.arrayRemove(...tokensToRemove),
        });
      }
    }
  } catch (err) {
    logger.error(`Error sending push notification to users/${recipientId}:`, err);
  }
}

// ─── TRIGGER 1: Chat Messages ───────────────────────────────────────────────
exports.onChatMessageCreated = onDocumentCreated(
  "chats/{chatId}/messages/{messageId}",
  async (event) => {
    const snapshot = event.data;
    if (!snapshot) return;

    const message = snapshot.data();
    const chatId = event.params.chatId;
    const messageId = event.params.messageId;
    const senderId = message.senderId;
    const text = (message.text || "").toString().trim();

    if (!senderId || !text) return;

    const db = admin.firestore();
    const chatSnap = await db.doc(`chats/${chatId}`).get();
    if (!chatSnap.exists) return;

    const chat = chatSnap.data() || {};
    const participants = Array.isArray(chat.participants) ? chat.participants : [];
    const recipientId = participants.find((uid) => uid !== senderId);

    if (!recipientId) return;

    const unreadCount = Number(chat[`unreadCount_${recipientId}`]) || 1;

    const senderSnap = await db.doc(`users/${senderId}`).get();
    const sender = senderSnap.data() || {};
    const senderName = sender.displayName || sender.email || "Student";
    const preview = text.length > 120 ? `${text.slice(0, 117)}...` : text;

    await sendPushToUser(
      recipientId,
      {
        title: senderName,
        body: preview,
        data: {
          type: "chat",
          chatId,
          messageId,
          senderId,
          senderName,
          recipientId,
          unreadCount: String(unreadCount),
          body: preview,
        },
      },
      "chat",
    );
  },
);

// ─── TRIGGER 2: Waves ───────────────────────────────────────────────────────
exports.onWaveCreated = onDocumentCreated(
  "waves/{waveId}",
  async (event) => {
    const snapshot = event.data;
    if (!snapshot) return;

    const wave = snapshot.data();
    const receiverId = wave.receiverId;
    const senderId = wave.senderId;
    const senderName = wave.senderName || "Someone";
    const isReply = wave.isReply === true;

    if (!receiverId || receiverId === senderId) return;

    const title = isReply ? "Howdy Back" : "Howdy Received";
    const body = isReply
      ? `${senderName} howdy'd back at you!`
      : `${senderName} sent you a Howdy! Tap to howdy back`;

    await sendPushToUser(
      receiverId,
      {
        title,
        body,
        data: {
          type: "wave",
          senderId,
          senderName,
          waveId: event.params.waveId,
          isReply: isReply ? "true" : "false",
        },
      },
      "waves",
    );
  },
);

// ─── TRIGGER 3: Follow Requests & Follows ──────────────────────────────────
exports.onFollowCreated = onDocumentCreated(
  "follows/{followId}",
  async (event) => {
    const snapshot = event.data;
    if (!snapshot) return;

    const follow = snapshot.data();
    const followerId = follow.followerId;
    const followingId = follow.followingId;
    const status = follow.status || "pending";

    if (!followingId || followingId === followerId) return;

    const db = admin.firestore();
    const followerSnap = await db.doc(`users/${followerId}`).get();
    const follower = followerSnap.data() || {};
    const followerName = follower.displayName || follower.email || "Someone";

    const title = status === "pending" ? "New Follow Request" : "New Follower 🎉";
    const body = status === "pending"
      ? `${followerName} sent you a follow request.`
      : `${followerName} started following you.`;

    await sendPushToUser(
      followingId,
      {
        title,
        body,
        data: {
          type: "follow_request",
          followerId,
          followerName,
          followDocId: event.params.followId,
        },
      },
      "follows",
    );
  },
);

// ─── TRIGGER 4: Follow Accepted ────────────────────────────────────────────
exports.onFollowUpdated = onDocumentUpdated(
  "follows/{followId}",
  async (event) => {
    const before = event.data.before.data();
    const after = event.data.after.data();

    // Check if status changed from pending -> accepted
    if (before.status === "pending" && after.status === "accepted") {
      const followerId = after.followerId;
      const followingId = after.followingId;

      if (!followerId) return;

      const db = admin.firestore();
      const followingSnap = await db.doc(`users/${followingId}`).get();
      const following = followingSnap.data() || {};
      const followingName = following.displayName || following.email || "Someone";

      await sendPushToUser(
        followerId,
        {
          title: "Follow Request Accepted ✨",
          body: `${followingName} accepted your follow request. You can now chat!`,
          data: {
            type: "follow_accept",
            followingId,
            followingName,
            followDocId: event.params.followId,
          },
        },
        "follows",
      );
    }
  },
);

// ─── TRIGGER 5: Direct Notification Documents ──────────────────────────────
exports.onNotificationCreated = onDocumentCreated(
  "notifications/{notificationId}",
  async (event) => {
    const snapshot = event.data;
    if (!snapshot) return;

    const notif = snapshot.data();
    const recipientId = notif.recipientId || notif.uid;
    const title = notif.title || "UTOPIA";
    const body = notif.body || notif.message || "";
    const type = notif.type || "general";

    if (!recipientId || !body) return;

    // Direct chat notifications are handled exclusively by onChatMessageCreated
    if (type === "chat") {
      logger.info(`Ignoring direct chat notification doc ${event.params.notificationId} to prevent duplicate pushes`);
      return;
    }

    // Determine notification category for user preference checks
    const category = type === "chat" ? "chat"
      : (type === "event" || type === "broadcast" || type === "certificate") ? "events"
        : null;

    await sendPushToUser(
      recipientId,
      {
        title,
        body,
        data: {
          type,
          notificationId: event.params.notificationId,
          chatId: notif.chatId || "",
          senderId: notif.senderId || "",
          senderName: notif.senderName || title || "",
          recipientId: recipientId,
          body: body,
          messageId: notif.messageId || "",
        },
      },
      category,
    );
  },
);


// ─── TRIGGER 6: Utopia Chat (Global / Campus Community Messages) ───────────
exports.onUniChatMessageCreated = onDocumentCreated(
  "uni_chats/{universityId}/messages/{messageId}",
  async (event) => {
    const snapshot = event.data;
    if (!snapshot) return;

    const message = snapshot.data();
    const universityId = event.params.universityId;
    const messageId = event.params.messageId;
    const senderId = message.senderId;
    const senderName = message.senderName || "Student";
    const text = (message.text || "").toString().trim();

    if (!senderId || !text) return;

    const preview = text.length > 120 ? `${text.slice(0, 117)}...` : text;
    const db = admin.firestore();

    const replyTo = message.replyTo || null;
    let repliedUserId = null;

    if (replyTo && replyTo.senderId && replyTo.senderId !== senderId) {
      repliedUserId = replyTo.senderId;
    }

    const notifiedUids = new Set();
    notifiedUids.add(senderId);

    // 1. If someone replied to a specific user, deliver a "replied to you" notification
    if (repliedUserId) {
      try {
        const repliedUserSnap = await db.doc(`users/${repliedUserId}`).get();
        if (repliedUserSnap.exists) {
          const repliedUserData = repliedUserSnap.data() || {};
          const notifPrefs = repliedUserData.notification_preferences || {};
          const utopiaMode = (
            repliedUserData.notif_utopia_chat_mode ||
            notifPrefs.utopia_chat ||
            "replies"
          ).toString().toLowerCase();

          const isOverallChatEnabled = (
            repliedUserData.notif_chat_enabled !== false &&
            notifPrefs.chat !== false
          );

          if (isOverallChatEnabled && utopiaMode !== "off") {
            notifiedUids.add(repliedUserId);
            await sendPushToUser(
              repliedUserId,
              {
                title: `${senderName} replied to you in Utopia Chat`,
                body: preview,
                data: {
                  type: "uni_chat",
                  universityId,
                  messageId,
                  senderId,
                  senderName,
                  body: preview,
                },
              },
              null,
            );
          }
        }
      } catch (err) {
        logger.error(`Error processing reply notification for ${repliedUserId}:`, err);
      }
    }

    // 2. Notify users who selected "all" messages for Utopia Chat
    try {
      const allSubscribersSnap = await db
        .collection("users")
        .where("notif_utopia_chat_mode", "==", "all")
        .get();

      for (const doc of allSubscribersSnap.docs) {
        const uid = doc.id;
        if (notifiedUids.has(uid)) continue;

        const userData = doc.data() || {};
        const notifPrefs = userData.notification_preferences || {};
        if (userData.notif_chat_enabled === false || notifPrefs.chat === false) {
          continue;
        }

        // Check university scoping if applicable
        const userUni = userData.selectedUniversityId || userData.universityId || "";
        if (universityId !== "support" && userUni && userUni !== universityId) {
          continue;
        }

        notifiedUids.add(uid);
        await sendPushToUser(
          uid,
          {
            title: `Utopia Chat • ${senderName}`,
            body: preview,
            data: {
              type: "uni_chat",
              universityId,
              messageId,
              senderId,
              senderName,
              body: preview,
            },
          },
          null,
        );
      }
    } catch (err) {
      logger.error(`Error broadcasting all-messages push for uni_chat ${universityId}:`, err);
    }
  },
);

/**
 * Scheduled Cloud Function to reset SciWordle weekly scores and streaks
 * every Monday at 00:00 IST (Asia/Kolkata).
 */
exports.resetSciwordleWeeklyScores = onSchedule(
  {
    schedule: "0 0 * * 1", // Every Monday at 00:00
    timeZone: "Asia/Kolkata",
    retryCount: 3,
  },
  async (event) => {
    logger.info("Starting weekly SciWordle score reset for all users...");
    const db = admin.firestore();

    // Compute current weekKey for Asia/Kolkata: YYYY-W-MM-DD
    const now = new Date();
    const istOffsetMs = 5.5 * 60 * 60 * 1000;
    const istDate = new Date(now.getTime() + istOffsetMs);
    const dayOfWeek = istDate.getUTCDay(); // 0 is Sunday, 1 is Monday
    const diffToMonday = dayOfWeek === 0 ? 6 : dayOfWeek - 1;
    const monday = new Date(istDate.getTime() - diffToMonday * 24 * 60 * 60 * 1000);
    const mY = String(monday.getUTCFullYear()).padStart(4, "0");
    const mM = String(monday.getUTCMonth() + 1).padStart(2, "0");
    const mD = String(monday.getUTCDate()).padStart(2, "0");
    const currentWeekKey = `${mY}-W-${mM}-${mD}`;

    try {
      const scoresSnap = await db.collection("sciwordle_scores").get();
      if (scoresSnap.empty) {
        logger.info("No sciwordle_scores documents found to reset.");
        return;
      }

      let batch = db.batch();
      let batchCount = 0;
      let totalReset = 0;

      for (const doc of scoresSnap.docs) {
        const data = doc.data() || {};
        if (data.weekKey !== currentWeekKey) {
          batch.update(doc.ref, {
            totalScore: 0,
            streak: 0,
            weekKey: currentWeekKey,
            updatedAt: admin.firestore.FieldValue.serverTimestamp(),
          });
          batchCount++;

          // Also clean up users doc badge & weekly fields
          const userRef = db.collection("users").doc(doc.id);
          batch.set(
            userRef,
            {
              sciwordleScore: 0,
              sciwordleStreak: 0,
              sciwordleWeekKey: currentWeekKey,
              sciwordleTitle: admin.firestore.FieldValue.delete(),
            },
            { merge: true }
          );
          batchCount++;
          totalReset++;

          // Commit in chunks under the 500 operations Firestore limit
          if (batchCount >= 400) {
            await batch.commit();
            batch = db.batch();
            batchCount = 0;
          }
        }
      }

      if (batchCount > 0) {
        await batch.commit();
      }

      logger.info(`Successfully reset ${totalReset} SciWordle player scores for week ${currentWeekKey}.`);
    } catch (error) {
      logger.error("Error during weekly SciWordle score reset:", error);
    }
  }
);

// ============================================================================
// MODERATOR VERIFICATION, OTP (RESEND + PHONE), AND 30-DAY INACTIVITY SYSTEM
// ============================================================================

const MODERATOR_TTL_MS = 30 * 24 * 60 * 60 * 1000;
const OTP_TTL_MS = 10 * 60 * 1000;
const OTP_RESEND_COOLDOWN_MS = 45 * 1000;
const AUS_EMAIL_DOMAIN = "adityauniversity.in";
const ACET_EMAIL_DOMAIN = "acet.ac.in";
const PRAGATI_EMAIL_DOMAIN = "pragati.ac.in";
const ALLOWED_UNI_EMAIL_REGEX =
  /^[a-z0-9._+-]+@(adityauniversity\.in|acet\.ac\.in|pragati\.ac\.in)$/;

function isAcetText(value) {
  const s = (value || "").toString().trim().toLowerCase();
  if (!s) return false;
  return (
    s === "acet" ||
    s === "aec" ||
    s === ACET_EMAIL_DOMAIN ||
    /\bacet\b/.test(s) ||
    s.includes("aditya college of engineering")
  );
}

function isPragatiText(value) {
  const s = (value || "").toString().trim().toLowerCase();
  if (!s) return false;
  return (
    s === "prag" ||
    s === "pragati" ||
    s === "pragathi" ||
    s === PRAGATI_EMAIL_DOMAIN ||
    /\bprag\b/.test(s) ||
    s.includes("pragati") ||
    s.includes("pragathi")
  );
}

function resolveOtpEmailDomain({ college, callerData }) {
  const explicit = (college || "").toString().trim().toLowerCase();
  if (explicit) {
    if (isPragatiText(explicit)) return PRAGATI_EMAIL_DOMAIN;
    if (isAcetText(explicit)) return ACET_EMAIL_DOMAIN;
    if (explicit === "aus" || explicit.includes("aditya university") || explicit === AUS_EMAIL_DOMAIN) {
      return AUS_EMAIL_DOMAIN;
    }
  }

  const data = callerData || {};
  const candidates = [
    data.college,
    data.selectedUniversityId,
    data.universityId,
    data.universityName,
    data.university,
  ];
  if (candidates.some((c) => isPragatiText(c))) {
    return PRAGATI_EMAIL_DOMAIN;
  }
  if (candidates.some((c) => isAcetText(c))) {
    return ACET_EMAIL_DOMAIN;
  }
  const userEmail = (data.email || "").toString().trim().toLowerCase();
  if (userEmail.endsWith(`@${PRAGATI_EMAIL_DOMAIN}`)) {
    return PRAGATI_EMAIL_DOMAIN;
  }
  if (userEmail.endsWith(`@${ACET_EMAIL_DOMAIN}`)) {
    return ACET_EMAIL_DOMAIN;
  }
  return AUS_EMAIL_DOMAIN;
}

function normalizeRollNo(raw) {
  return (raw || "").toString().trim().toUpperCase().replace(/[^0-9A-Z]/g, "");
}

function hashOtpCode(uid, code) {
  return crypto.createHash("sha256").update(`${uid}:${code}`).digest("hex");
}

function isUserBlockedData(userData) {
  if (!userData) return false;
  const role = (userData.role || "").toString().trim().toLowerCase();
  if (role === "superuser") return false;
  const status = (userData.accountStatus || "").toString().trim().toLowerCase();
  if (status === "banned" || userData.isBanned === true) return true;
  if (status === "suspended" && userData.suspendedUntil) {
    const untilMs = userData.suspendedUntil.toMillis
      ? userData.suspendedUntil.toMillis()
      : new Date(userData.suspendedUntil).getTime();
    return Number.isFinite(untilMs) && untilMs > Date.now();
  }
  return false;
}

async function verifyBearerToken(req) {
  const authHeader = req.headers.authorization || "";
  if (!authHeader.startsWith("Bearer ")) {
    const err = new Error("Missing Authorization Bearer token.");
    err.status = 401;
    throw err;
  }
  const idToken = authHeader.slice(7).trim();
  if (!idToken) {
    const err = new Error("Empty Authorization token.");
    err.status = 401;
    throw err;
  }
  return admin.auth().verifyIdToken(idToken);
}

async function claimRollAndPromoteModerator(
  db,
  { uid, rollNo, method, verifiedEmail = null, verifiedPhone = null }
) {
  const cleanRoll = normalizeRollNo(rollNo);
  const expiresAt = admin.firestore.Timestamp.fromMillis(Date.now() + MODERATOR_TTL_MS);

  await db.runTransaction(async (tx) => {
    const userRef = db.collection("users").doc(uid);
    const userSnap = await tx.get(userRef);
    const userData = userSnap.exists ? (userSnap.data() || {}) : {};

    if (isUserBlockedData(userData)) {
      const err = new Error("Your account is currently suspended or banned.");
      err.status = 403;
      throw err;
    }

    if (cleanRoll) {
      const claimRef = db.collection("roll_claims").doc(cleanRoll);
      const claimSnap = await tx.get(claimRef);
      if (claimSnap.exists) {
        const claimData = claimSnap.data() || {};
        if (claimData.uid && claimData.uid !== uid) {
          const err = new Error(
            `Roll number ${cleanRoll} is already verified on another UTOPIA account.`
          );
          err.status = 409;
          throw err;
        }
      }
      tx.set(
        claimRef,
        {
          uid,
          rollNo: cleanRoll,
          method,
          verifiedEmail: verifiedEmail || null,
          verifiedPhone: verifiedPhone || null,
          verifiedAt: claimSnap.exists
            ? (claimSnap.data().verifiedAt || admin.firestore.FieldValue.serverTimestamp())
            : admin.firestore.FieldValue.serverTimestamp(),
          updatedAt: admin.firestore.FieldValue.serverTimestamp(),
        },
        { merge: true }
      );
    }

    const currentRole = (userData.role || "user").toString().trim().toLowerCase();
    const nextRole =
      currentRole === "superuser" || currentRole === "admin" ? currentRole : "moderator";

    const updatePayload = {
      role: nextRole,
      moderatorVerified: true,
      moderatorMethod: method,
      verifiedAt: admin.firestore.FieldValue.serverTimestamp(),
      lastModeratorActivityAt: admin.firestore.FieldValue.serverTimestamp(),
      moderatorExpiresAt: expiresAt,
      revokedReason: admin.firestore.FieldValue.delete(),
    };
    if (cleanRoll) {
      updatePayload.verifiedRollNo = cleanRoll;
      updatePayload.rollNumber = userData.rollNumber || cleanRoll;
    }
    if (verifiedEmail) {
      updatePayload.verifiedUniversityEmail = verifiedEmail;
    }
    if (verifiedPhone) {
      updatePayload.verifiedPhone = verifiedPhone;
    }

    tx.set(userRef, updatePayload, { merge: true });
  });

  return { expiresAtMs: expiresAt.toMillis() };
}

async function sendResendOtpEmail({ apiKey, toEmail, otpCode, rollNo }) {
  const collegeLabel = toEmail.endsWith(`@${PRAGATI_EMAIL_DOMAIN}`)
    ? "Pragati Engineering College"
    : (toEmail.endsWith(`@${ACET_EMAIL_DOMAIN}`)
      ? "ACET (Aditya College of Engineering &amp; Technology)"
      : "Aditya University");
  const response = await fetch("https://api.resend.com/emails", {
    method: "POST",
    headers: {
      Authorization: `Bearer ${apiKey}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({
      from: "UTOPIA Verification <verify@infernokairos.in>",
      reply_to: "support@infernokairos.in",
      to: [toEmail],
      subject: `Your UTOPIA verification code: ${otpCode}`,
      text: [
        `Your UTOPIA verification code is: ${otpCode}`,
        rollNo ? `Roll Number: ${rollNo}` : null,
        "",
        "Enter this code in the UTOPIA app to complete your verification. It expires in 10 minutes.",
        "If you did not request this code, you can safely ignore this email.",
        "",
        "Need help? Reply to this email or contact support@infernokairos.in",
      ]
        .filter((line) => line !== null)
        .join("\n"),
      html: `<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>UTOPIA Verification Code</title>
</head>
<body style="margin:0;padding:0;background-color:#F9FAFB;font-family:-apple-system,BlinkMacSystemFont,'Inter','Segoe UI',Roboto,sans-serif;color:#111827;">
  <table role="presentation" width="100%" cellspacing="0" cellpadding="0" style="padding:24px 12px;">
    <tr>
      <td align="center">
        <table role="presentation" width="100%" cellspacing="0" cellpadding="0" style="max-width:460px;background:#FFFFFF;border-radius:14px;padding:28px 24px;border:1px solid #E5E7EB;">
          <tr>
            <td style="font-size:22px;font-weight:700;letter-spacing:-0.6px;padding-bottom:14px;">
              utopia<span style="color:#6750A4;">.</span>
            </td>
          </tr>
          <tr>
            <td style="font-size:15px;line-height:1.5;color:#374151;padding-bottom:16px;">
              Use the verification code below to verify your ${collegeLabel} student status${rollNo ? ` for <strong>${rollNo}</strong>` : ""} in the UTOPIA app.
            </td>
          </tr>
          <tr>
            <td style="background:#F3F4F6;border-radius:12px;padding:18px;text-align:center;font-size:30px;font-weight:700;letter-spacing:6px;color:#111827;">
              ${otpCode}
            </td>
          </tr>
          <tr>
            <td style="font-size:13px;line-height:1.5;color:#6B7280;padding-top:16px;">
              This code expires in 10 minutes. If you did not request this verification, you can safely ignore this email.
            </td>
          </tr>
          <tr>
            <td style="font-size:12px;line-height:1.5;color:#9CA3AF;padding-top:20px;border-top:1px solid #F3F4F6;">
              Sent by UTOPIA · <a href="https://infernokairos.in/utopia/policy/" style="color:#6B7280;text-decoration:underline;">Privacy Policy</a> · Questions? Reply to <a href="mailto:support@infernokairos.in" style="color:#6B7280;text-decoration:underline;">support@infernokairos.in</a>
            </td>
          </tr>
        </table>
      </td>
    </tr>
  </table>
</body>
</html>`,
    }),
  });

  if (!response.ok) {
    const bodyText = await response.text();
    logger.error(`Resend API error (${response.status}): ${bodyText}`);
    throw new Error("Failed to deliver OTP email. Please try again.");
  }
}

function escapeHtmlBasic(str) {
  return String(str || "")
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;");
}

async function sendResendSupportEmail({
  apiKey,
  uid,
  userName,
  userEmail,
  title,
  description,
  imageUrls,
}) {
  const safeName = (userName || "Student").toString().trim() || "Student";
  const safeEmail = (userEmail || "").toString().trim();
  const safeTitle = (title || "UTOPIA Support Report").toString().trim().slice(0, 180);
  const safeDesc = (description || "").toString().trim().slice(0, 12000);
  const safeImg = (imageUrls || "").toString().trim().slice(0, 1000);

  const canReplyToUser =
    safeEmail.includes("@") &&
    !safeEmail.endsWith("@quick.utopia.app") &&
    safeEmail !== "noreply@utopia.app" &&
    safeEmail !== "unknown@utopia.app";

  const textBody = [
    safeDesc,
    "",
    "---",
    `User: ${safeName}`,
    `Email: ${safeEmail || "N/A"}`,
    `UID: ${uid || "N/A"}`,
    safeImg && safeImg !== "No images uploaded." ? `Attachment: ${safeImg}` : null,
  ]
    .filter((line) => line !== null)
    .join("\n");

  const htmlBody = `<!DOCTYPE html>
<html lang="en">
<head><meta charset="UTF-8" /></head>
<body style="margin:0;padding:16px;background:#F9FAFB;font-family:-apple-system,BlinkMacSystemFont,'Inter','Segoe UI',Roboto,sans-serif;color:#111827;">
  <div style="max-width:620px;margin:0 auto;background:#FFFFFF;border:1px solid #E5E7EB;border-radius:12px;padding:20px;">
    <div style="font-size:16px;font-weight:700;margin-bottom:8px;">${escapeHtmlBasic(safeTitle)}</div>
    <div style="font-size:12px;color:#6B7280;margin-bottom:16px;">
      From: <strong>${escapeHtmlBasic(safeName)}</strong> (${escapeHtmlBasic(safeEmail || "N/A")}) · UID: ${escapeHtmlBasic(uid || "N/A")}
    </div>
    <pre style="white-space:pre-wrap;word-break:break-word;background:#F3F4F6;padding:14px;border-radius:8px;font-family:ui-monospace,SFMono-Regular,Menlo,monospace;font-size:12.5px;line-height:1.5;color:#111827;margin:0;">${escapeHtmlBasic(safeDesc)}</pre>
    ${safeImg && safeImg !== "No images uploaded." ? `<div style="margin-top:12px;font-size:12.5px;">Attachment: ${escapeHtmlBasic(safeImg)}</div>` : ""}
  </div>
</body>
</html>`;

  const response = await fetch("https://api.resend.com/emails", {
    method: "POST",
    headers: {
      Authorization: `Bearer ${apiKey}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({
      from: "UTOPIA Support <support@infernokairos.in>",
      reply_to: canReplyToUser ? safeEmail : "support@infernokairos.in",
      to: ["johnmosesg150@gmail.com"],
      subject: `[UTOPIA] ${safeTitle}`,
      text: textBody,
      html: htmlBody,
    }),
  });

  if (!response.ok) {
    const bodyText = await response.text();
    logger.error(`Resend support mail error (${response.status}): ${bodyText}`);
    throw new Error(`Failed to send mail (${response.status})`);
  }
}

exports.moderatorApi = onRequest(
  {
    region: "us-central1",
    cors: true,
    secrets: [resendApiKey],
  },
  async (req, res) => {
    if (req.method !== "POST") {
      res.status(405).json({ ok: false, error: "Method not allowed" });
      return;
    }

    try {
      const decoded = await verifyBearerToken(req);
      const uid = decoded.uid;
      const db = admin.firestore();
      const body = req.body && typeof req.body === "object" ? req.body : {};
      const action = (body.action || "").toString().trim();

      const callerSnap = await db.collection("users").doc(uid).get();
      const callerData = callerSnap.exists ? (callerSnap.data() || {}) : {};

      if (action === "send_support_email") {
        const title = (body.title || "").toString().trim();
        const description = (body.description || "").toString().trim();
        if (!description) {
          res.status(400).json({ ok: false, error: "Description is required." });
          return;
        }
        await sendResendSupportEmail({
          apiKey: resendApiKey.value(),
          uid,
          userName: body.userName || callerData.displayName || callerData.name || decoded.name || "Student",
          userEmail: body.userEmail || decoded.email || callerData.email || "",
          title: title || "UTOPIA Support Report",
          description,
          imageUrls: body.imageUrls || "",
        });
        res.json({ ok: true });
        return;
      }

      if (isUserBlockedData(callerData)) {
        res.status(403).json({
          ok: false,
          error: "Your account is currently suspended or banned.",
        });
        return;
      }

      if (action === "lookup_phone_for_otp") {
        const rollNo = normalizeRollNo(body.rollNo);
        const last4 = (body.last4 || "").toString().replace(/\D/g, "");
        if (!rollNo || last4.length !== 4) {
          res.status(400).json({
            ok: false,
            error: "Enter a valid Roll Number and the last 4 digits of your phone.",
          });
          return;
        }

        const studentSnap = await db.collection("student_directory").doc(rollNo).get();
        if (!studentSnap.exists) {
          res.status(404).json({
            ok: false,
            error: `Roll number ${rollNo} was not found in the student directory. Use Email OTP (@adityauniversity.in / @acet.ac.in) or Manual Approval.`,
          });
          return;
        }

        const claimSnap = await db.collection("roll_claims").doc(rollNo).get();
        if (claimSnap.exists && claimSnap.data().uid && claimSnap.data().uid !== uid) {
          res.status(409).json({
            ok: false,
            error: `Roll number ${rollNo} is already linked to another UTOPIA account.`,
          });
          return;
        }

        const student = studentSnap.data() || {};
        if (!student.phoneE164 || !student.phoneLast4) {
          res.status(400).json({
            ok: false,
            error:
              "No valid mobile number is on file for this roll number. Please use Email OTP (@adityauniversity.in / @acet.ac.in) or Manual Approval.",
          });
          return;
        }

        if (student.phoneLast4 !== last4) {
          res.status(403).json({
            ok: false,
            error: "Those last 4 digits do not match the mobile number linked to this Roll Number.",
          });
          return;
        }

        res.json({
          ok: true,
          rollNo,
          phoneE164: student.phoneE164,
          name: student.name || "",
          branch: student.branch || "",
        });
        return;
      }

      if (action === "complete_phone_verification") {
        const rollNo = normalizeRollNo(body.rollNo);
        const verifiedPhone = (decoded.phone_number || "").toString().trim();
        if (!rollNo) {
          res.status(400).json({ ok: false, error: "Roll number is required." });
          return;
        }
        if (!verifiedPhone) {
          res.status(400).json({
            ok: false,
            error: "Phone OTP has not been linked to your account yet.",
          });
          return;
        }

        const studentSnap = await db.collection("student_directory").doc(rollNo).get();
        if (!studentSnap.exists) {
          res.status(404).json({ ok: false, error: "Student record not found." });
          return;
        }
        const student = studentSnap.data() || {};
        if (student.phoneE164 !== verifiedPhone) {
          res.status(403).json({
            ok: false,
            error: "Verified phone number does not match the student record.",
          });
          return;
        }

        const result = await claimRollAndPromoteModerator(db, {
          uid,
          rollNo,
          method: "sms_otp",
          verifiedPhone,
        });

        res.json({
          ok: true,
          role: "moderator",
          rollNo,
          expiresAtMs: result.expiresAtMs,
        });
        return;
      }

      if (action === "request_email_otp") {
        const rawRoll = normalizeRollNo(body.rollNo);
        const targetDomain = resolveOtpEmailDomain({
          college: body.college || body.emailDomain,
          callerData,
        });
        let email = (body.email || "").toString().trim().toLowerCase();
        if (!email && rawRoll) {
          email = `${rawRoll.toLowerCase()}@${targetDomain}`;
        }
        if (!ALLOWED_UNI_EMAIL_REGEX.test(email)) {
          res.status(400).json({
            ok: false,
            error: "Enter a valid Roll Number.",
          });
          return;
        }

        const derivedRoll = rawRoll || normalizeRollNo(email.split("@")[0]);
        if (!derivedRoll) {
          res.status(400).json({ ok: false, error: "Could not determine Roll Number." });
          return;
        }

        const claimSnap = await db.collection("roll_claims").doc(derivedRoll).get();
        if (claimSnap.exists && claimSnap.data().uid && claimSnap.data().uid !== uid) {
          res.status(409).json({
            ok: false,
            error: `Roll number ${derivedRoll} is already linked to another UTOPIA account.`,
          });
          return;
        }

        // If the roll is in student_directory and has a uniEmail recorded, enforce consistency
        // unless the user enters the canonical <rollno>@<domain> email.
        const studentSnap = await db.collection("student_directory").doc(derivedRoll).get();
        if (studentSnap.exists) {
          const student = studentSnap.data() || {};
          const recordedEmail = (student.uniEmail || "").toString().trim().toLowerCase();
          const emailDomain = email.split("@")[1] || targetDomain;
          const canonicalEmail = `${derivedRoll.toLowerCase()}@${emailDomain}`;
          if (recordedEmail && email !== recordedEmail && email !== canonicalEmail) {
            res.status(403).json({
              ok: false,
              error: "This email does not match the university email on record for that Roll Number.",
            });
            return;
          }
        }

        const challengeRef = db.collection("otp_challenges").doc(uid);
        const challengeSnap = await challengeRef.get();
        if (challengeSnap.exists) {
          const prev = challengeSnap.data() || {};
          const prevCreatedMs = prev.createdAt && prev.createdAt.toMillis
            ? prev.createdAt.toMillis()
            : 0;
          if (Date.now() - prevCreatedMs < OTP_RESEND_COOLDOWN_MS) {
            const waitSec = Math.ceil(
              (OTP_RESEND_COOLDOWN_MS - (Date.now() - prevCreatedMs)) / 1000
            );
            res.status(429).json({
              ok: false,
              error: `Please wait ${waitSec}s before requesting another code.`,
            });
            return;
          }
        }

        const otpCode = String(crypto.randomInt(100000, 1000000));
        await challengeRef.set({
          uid,
          email,
          rollNo: derivedRoll,
          otpHash: hashOtpCode(uid, otpCode),
          attempts: 0,
          expiresAt: admin.firestore.Timestamp.fromMillis(Date.now() + OTP_TTL_MS),
          createdAt: admin.firestore.FieldValue.serverTimestamp(),
        });

        await sendResendOtpEmail({
          apiKey: resendApiKey.value(),
          toEmail: email,
          otpCode,
          rollNo: derivedRoll,
        });

        res.json({ ok: true, email, rollNo: derivedRoll });
        return;
      }

      if (action === "verify_email_otp") {
        const code = (body.code || "").toString().trim();
        if (!/^\d{6}$/.test(code)) {
          res.status(400).json({ ok: false, error: "Enter the 6-digit OTP code." });
          return;
        }

        const challengeRef = db.collection("otp_challenges").doc(uid);
        const challengeSnap = await challengeRef.get();
        if (!challengeSnap.exists) {
          res.status(404).json({
            ok: false,
            error: "No active OTP request found. Please request a new code.",
          });
          return;
        }

        const challenge = challengeSnap.data() || {};
        const expiresMs = challenge.expiresAt && challenge.expiresAt.toMillis
          ? challenge.expiresAt.toMillis()
          : 0;
        if (Date.now() > expiresMs) {
          await challengeRef.delete();
          res.status(410).json({
            ok: false,
            error: "OTP has expired. Please request a new code.",
          });
          return;
        }

        const attempts = Number(challenge.attempts || 0);
        if (attempts >= 5) {
          await challengeRef.delete();
          res.status(429).json({
            ok: false,
            error: "Too many incorrect attempts. Please request a new OTP.",
          });
          return;
        }

        if (hashOtpCode(uid, code) !== challenge.otpHash) {
          await challengeRef.update({
            attempts: admin.firestore.FieldValue.increment(1),
          });
          res.status(400).json({
            ok: false,
            error: `Incorrect OTP. ${4 - attempts} attempt(s) remaining.`,
          });
          return;
        }

        await challengeRef.delete();
        const result = await claimRollAndPromoteModerator(db, {
          uid,
          rollNo: challenge.rollNo,
          method: "email_otp",
          verifiedEmail: challenge.email,
        });

        res.json({
          ok: true,
          role: "moderator",
          rollNo: challenge.rollNo,
          expiresAtMs: result.expiresAtMs,
        });
        return;
      }

      if (action === "admin_action") {
        const callerRole = (callerData.role || "user").toString().trim().toLowerCase();
        if (callerRole !== "superuser" && callerRole !== "admin") {
          res.status(403).json({ ok: false, error: "Admin or Superuser access required." });
          return;
        }

        const subAction = (body.subAction || "").toString().trim();

        if (subAction === "approve_moderator_request") {
          const requestId = (body.requestId || "").toString().trim();
          if (!requestId) {
            res.status(400).json({ ok: false, error: "requestId is required." });
            return;
          }

          const reqRef = db.collection("moderator_requests").doc(requestId);
          const reqSnap = await reqRef.get();
          if (!reqSnap.exists) {
            res.status(404).json({ ok: false, error: "Moderator request not found." });
            return;
          }

          const reqData = reqSnap.data() || {};
          const targetUid = (reqData.uid || "").toString().trim();
          const rollNo = normalizeRollNo(reqData.rollNo);

          await claimRollAndPromoteModerator(db, {
            uid: targetUid,
            rollNo: reqData.isAditya === true ? rollNo : "",
            method: "manual",
            verifiedEmail: (reqData.email || "").toString().trim() || null,
          });

          await reqRef.update({
            status: "approved",
            reviewedBy: uid,
            reviewedAt: admin.firestore.FieldValue.serverTimestamp(),
          });

          await sendPushToUser(
            targetUid,
            {
              title: "Moderator Approved!",
              body: "You now have the Grey Moderator badge and can upload Academics resources.",
              data: { type: "moderator_approved" },
            },
            null
          );

          res.json({ ok: true });
          return;
        }

        if (subAction === "reject_moderator_request") {
          const requestId = (body.requestId || "").toString().trim();
          const reason = (body.reason || "Application could not be verified.").toString().trim();
          if (!requestId) {
            res.status(400).json({ ok: false, error: "requestId is required." });
            return;
          }

          const reqRef = db.collection("moderator_requests").doc(requestId);
          const reqSnap = await reqRef.get();
          if (!reqSnap.exists) {
            res.status(404).json({ ok: false, error: "Moderator request not found." });
            return;
          }
          const targetUid = (reqSnap.data().uid || "").toString().trim();

          await reqRef.update({
            status: "rejected",
            rejectionReason: reason,
            reviewedBy: uid,
            reviewedAt: admin.firestore.FieldValue.serverTimestamp(),
          });

          if (targetUid) {
            await sendPushToUser(
              targetUid,
              {
                title: "Moderator Application Update",
                body: `Your request was not approved: ${reason}`,
                data: { type: "moderator_rejected" },
              },
              null
            );
          }

          res.json({ ok: true });
          return;
        }

        if (subAction === "set_user_role") {
          const allowedRoles = callerRole === "superuser"
            ? ["user", "moderator", "admin"]
            : ["user", "moderator"];

          const targetUid = (body.targetUid || "").toString().trim();
          const targetRole = (body.targetRole || "").toString().trim().toLowerCase();
          if (!targetUid || !allowedRoles.includes(targetRole)) {
            res.status(targetUid && ["user", "moderator", "admin"].includes(targetRole) ? 403 : 400).json({
              ok: false,
              error: callerRole === "superuser"
                ? "Invalid targetUid or targetRole."
                : "Admins can only assign Student or Moderator roles.",
            });
            return;
          }
          if (targetUid === uid) {
            res.status(400).json({ ok: false, error: "You cannot change your own role here." });
            return;
          }

          const targetRef = db.collection("users").doc(targetUid);
          const targetSnap = await targetRef.get();
          const existingRole = (targetSnap.data()?.role || "user").toString().toLowerCase();
          if (existingRole === "superuser") {
            res.status(403).json({ ok: false, error: "Cannot modify another Superuser." });
            return;
          }
          if (callerRole !== "superuser" && existingRole === "admin") {
            res.status(403).json({ ok: false, error: "Only Level 1 Superusers can modify another Admin." });
            return;
          }

          const payload = {
            role: targetRole,
            moderatedAt: admin.firestore.FieldValue.serverTimestamp(),
            moderatedBy: uid,
          };

          if (targetRole === "moderator") {
            payload.moderatorVerified = true;
            payload.moderatorMethod = "admin_grant";
            payload.lastModeratorActivityAt = admin.firestore.FieldValue.serverTimestamp();
            payload.moderatorExpiresAt = admin.firestore.Timestamp.fromMillis(
              Date.now() + MODERATOR_TTL_MS
            );
            payload.revokedReason = admin.firestore.FieldValue.delete();
          } else if (targetRole === "user") {
            payload.moderatorVerified = false;
          }

          await targetRef.set(payload, { merge: true });
          res.json({ ok: true, targetRole });
          return;
        }

        if (subAction === "unlink_roll") {
          if (callerRole !== "superuser") {
            res.status(403).json({
              ok: false,
              error: "Only Level 1 Superusers can unlink roll numbers.",
            });
            return;
          }
          const rollNo = normalizeRollNo(body.rollNo);
          if (!rollNo) {
            res.status(400).json({ ok: false, error: "rollNo is required." });
            return;
          }
          const claimRef = db.collection("roll_claims").doc(rollNo);
          const claimSnap = await claimRef.get();
          if (claimSnap.exists) {
            const linkedUid = claimSnap.data().uid;
            await claimRef.delete();
            if (linkedUid) {
              await db.collection("users").doc(linkedUid).set(
                { verifiedRollNo: admin.firestore.FieldValue.delete() },
                { merge: true }
              );
            }
          }
          res.json({ ok: true });
          return;
        }

        res.status(400).json({ ok: false, error: `Unknown admin subAction: ${subAction}` });
        return;
      }

      if (action === "refresh_moderator_activity") {
        const resourceId = (body.resourceId || "").toString().trim();
        if (!resourceId) {
          res.status(400).json({ ok: false, error: "resourceId is required." });
          return;
        }
        const resourceSnap = await db.collection("academic_resources").doc(resourceId).get();
        if (!resourceSnap.exists) {
          res.status(404).json({ ok: false, error: "Academic resource not found." });
          return;
        }
        const resourceData = resourceSnap.data() || {};
        if ((resourceData.uploaderUid || "").toString().trim() !== uid) {
          res.status(403).json({ ok: false, error: "Only the uploader can refresh activity for this resource." });
          return;
        }
        const expiresAtMs = await refreshModeratorActivity(uid);
        res.json({ ok: true, moderatorExpiresAtMs: expiresAtMs });
        return;
      }

      res.status(400).json({ ok: false, error: `Unknown action: ${action}` });
    } catch (err) {
      const status = err.status || 500;
      logger.error("moderatorApi error:", err);
      res.status(status).json({
        ok: false,
        error: err.message || "Internal server error",
      });
    }
  }
);

async function refreshModeratorActivity(uid) {
  if (!uid) return null;
  const db = admin.firestore();
  const userRef = db.collection("users").doc(uid);
  const userSnap = await userRef.get();
  if (!userSnap.exists) return null;
  const data = userSnap.data() || {};
  const role = (data.role || "").toString().trim().toLowerCase();
  if (role !== "moderator" || data.moderatorVerified === false) return null;

  const expiresAtMs = Date.now() + MODERATOR_TTL_MS;
  await userRef.set(
    {
      lastModeratorActivityAt: admin.firestore.FieldValue.serverTimestamp(),
      moderatorExpiresAt: admin.firestore.Timestamp.fromMillis(expiresAtMs),
      revokedReason: admin.firestore.FieldValue.delete(),
    },
    { merge: true }
  );
  return expiresAtMs;
}

exports.onAcademicResourceCreated = onDocumentCreated(
  "academic_resources/{resourceId}",
  async (event) => {
    const data = event.data && event.data.data();
    if (!data || !data.uploaderUid) return;
    try {
      await refreshModeratorActivity(data.uploaderUid);
    } catch (err) {
      logger.error("onAcademicResourceCreated refresh error:", err);
    }
  }
);

exports.onAcademicResourceUpdated = onDocumentUpdated(
  "academic_resources/{resourceId}",
  async (event) => {
    const before = event.data && event.data.before ? (event.data.before.data() || {}) : {};
    const after = event.data && event.data.after ? (event.data.after.data() || {}) : {};
    if (!after.uploaderUid) return;

    // Only refresh moderator activity on real content edits, not download/report counter increments.
    const contentChanged =
      before.title !== after.title ||
      before.description !== after.description ||
      before.subject !== after.subject ||
      before.branch !== after.branch ||
      before.semester !== after.semester ||
      before.type !== after.type ||
      JSON.stringify(before.tags || []) !== JSON.stringify(after.tags || []) ||
      before.fileUrl !== after.fileUrl ||
      before.externalUrl !== after.externalUrl;

    if (!contentChanged) return;
    try {
      await refreshModeratorActivity(after.uploaderUid);
    } catch (err) {
      logger.error("onAcademicResourceUpdated refresh error:", err);
    }
  }
);

exports.revokeInactiveModerators = onSchedule(
  {
    schedule: "0 2 * * *", // Daily at 02:00 IST
    timeZone: "Asia/Kolkata",
    retryCount: 3,
  },
  async () => {
    const db = admin.firestore();
    const now = admin.firestore.Timestamp.now();
    try {
      const expiredSnap = await db
        .collection("users")
        .where("role", "==", "moderator")
        .where("moderatorExpiresAt", "<=", now)
        .get();

      if (expiredSnap.empty) {
        logger.info("No expired moderators found.");
        return;
      }

      let batch = db.batch();
      let ops = 0;
      const downgradedUids = [];

      for (const doc of expiredSnap.docs) {
        batch.set(
          doc.ref,
          {
            role: "user",
            moderatorVerified: false,
            revokedReason: "30_day_inactivity",
            revokedAt: admin.firestore.FieldValue.serverTimestamp(),
          },
          { merge: true }
        );
        ops++;
        downgradedUids.push(doc.id);
        if (ops >= 400) {
          await batch.commit();
          batch = db.batch();
          ops = 0;
        }
      }
      if (ops > 0) {
        await batch.commit();
      }

      for (const uid of downgradedUids) {
        await sendPushToUser(
          uid,
          {
            title: "Moderator Verification Expired",
            body: "No Academics activity for 30 days. Re-verify anytime to upload resources again.",
            data: { type: "moderator_expired" },
          },
          null
        );
      }
      logger.info(`Revoked ${downgradedUids.length} inactive moderator(s).`);
    } catch (err) {
      logger.error("revokeInactiveModerators error:", err);
    }
  }
);

// ============================================================================
// QUICK LOGIN (USERNAME + PASSWORD) & CROSS-DEVICE AUTHENTICATION
// ============================================================================

const QUICK_USERNAME_REGEX = /^[a-z0-9][a-z0-9._-]{1,22}[a-z0-9]$/;
const QUICK_PASSWORD_ALPHABET = "abcdefghjkmnpqrstuvwxyz23456789";
const QUICK_TEMP_TTL_MS = 24 * 60 * 60 * 1000;

function isQuickAccountExpiredData(userData, nowMs = Date.now()) {
  if (!userData || userData.isTempQuickAccount !== true) return false;
  if (userData.authProvider === "google") return false;
  const exp = userData.quickExpiresAt;
  if (!exp) return false;
  const expMs = typeof exp.toMillis === "function"
    ? exp.toMillis()
    : (exp instanceof Date ? exp.getTime() : Number(exp));
  return Number.isFinite(expMs) && expMs <= nowMs;
}

async function deleteDocsByQuery(db, query) {
  while (true) {
    const snap = await query.limit(400).get();
    if (snap.empty) break;
    const batch = db.batch();
    for (const doc of snap.docs) {
      batch.delete(doc.ref);
    }
    await batch.commit();
    if (snap.size < 400) break;
  }
}

async function copySubcollectionDocs(srcColRef, dstColRef) {
  const snap = await srcColRef.get();
  if (snap.empty) return;
  let batch = srcColRef.firestore.batch();
  let count = 0;
  for (const doc of snap.docs) {
    const dstDocRef = dstColRef.doc(doc.id);
    batch.set(dstDocRef, doc.data(), { merge: true });
    count++;
    if (count >= 400) {
      await batch.commit();
      batch = srcColRef.firestore.batch();
      count = 0;
    }
  }
  if (count > 0) {
    await batch.commit();
  }
}

async function permanentlyDeleteUserAccount(db, uid, userData = {}, options = {}) {
  if (!uid) return;
  const skipUsername = normalizeQuickUsername(options.skipUsername || "");

  // 1. Release Quick Login username reservations
  const quickUsername = normalizeQuickUsername(userData.quickUsername || "");
  if (quickUsername && quickUsername !== skipUsername) {
    const unameRef = db.collection("usernames").doc(quickUsername);
    const unameSnap = await unameRef.get();
    if (unameSnap.exists && unameSnap.data()?.uid === uid) {
      await unameRef.delete().catch(() => {});
    }
  }

  const ownedUsernames = await db.collection("usernames").where("uid", "==", uid).get();
  if (!ownedUsernames.empty) {
    const batch = db.batch();
    for (const doc of ownedUsernames.docs) {
      if (skipUsername && doc.id === skipUsername) continue;
      batch.delete(doc.ref);
    }
    await batch.commit().catch(() => {});
  }

  // 2. Delete direct chats (and nested messages) involving this user
  const userChatsSnap = await db
    .collection("chats")
    .where("participants", "array-contains", uid)
    .get()
    .catch(() => null);
  if (userChatsSnap && !userChatsSnap.empty) {
    for (const chatDoc of userChatsSnap.docs) {
      await db.recursiveDelete(chatDoc.ref).catch(() => {});
    }
  }

  // 3. Delete campus / university chat messages authored by this user
  try {
    const uniChatRefs = await db.collection("uni_chats").listDocuments();
    const seenUniIds = new Set();
    const targets = [];
    for (const ref of uniChatRefs) {
      seenUniIds.add(ref.id);
      targets.push(ref);
    }
    if (!seenUniIds.has("support")) {
      targets.push(db.collection("uni_chats").doc("support"));
    }
    await Promise.all(
      targets.map((ref) =>
        deleteDocsByQuery(
          db,
          ref.collection("messages").where("senderId", "==", uid)
        ).catch(() => {})
      )
    );
  } catch (err) {
    logger.warn(`Failed cleaning uni_chats messages for ${uid}:`, err);
  }

  // 4. Delete owned classes and remove membership/writer references from other classes
  try {
    const ownedClassesSnap = await db
      .collection("classes")
      .where("creatorUid", "==", uid)
      .get();
    for (const doc of ownedClassesSnap.docs) {
      await db.recursiveDelete(doc.ref).catch(() => {});
    }

    const [memberClassesSnap, writerClassesSnap] = await Promise.all([
      db.collection("classes").where("memberUids", "array-contains", uid).get(),
      db.collection("classes").where("writerUids", "array-contains", uid).get(),
    ]);
    const classUpdates = new Map();
    for (const doc of [...memberClassesSnap.docs, ...writerClassesSnap.docs]) {
      const data = doc.data() || {};
      if (data.creatorUid === uid) continue;
      classUpdates.set(doc.id, doc);
    }
    for (const doc of classUpdates.values()) {
      const data = doc.data() || {};
      const wasMember = Array.isArray(data.memberUids) && data.memberUids.includes(uid);
      const currentCount = Number(data.memberCount || 0);
      const nextCount = wasMember && currentCount > 0 ? currentCount - 1 : currentCount;
      await doc.ref
        .update({
          memberUids: admin.firestore.FieldValue.arrayRemove(uid),
          writerUids: admin.firestore.FieldValue.arrayRemove(uid),
          memberCount: nextCount,
        })
        .catch(() => {});
    }
  } catch (err) {
    logger.warn(`Failed cleaning classes for ${uid}:`, err);
  }

  // 5. Remove uid from likes / helpful / report arrays on community content
  const removeFromArrayField = async (collectionName, arrayField, countField = null) => {
    try {
      const snap = await db
        .collection(collectionName)
        .where(arrayField, "array-contains", uid)
        .get();
      if (snap.empty) return;
      let batch = db.batch();
      let ops = 0;
      for (const doc of snap.docs) {
        const data = doc.data() || {};
        const update = {
          [arrayField]: admin.firestore.FieldValue.arrayRemove(uid),
        };
        if (countField) {
          const cur = Number(data[countField] || 0);
          update[countField] = cur > 0 ? cur - 1 : 0;
        }
        batch.update(doc.ref, update);
        ops++;
        if (ops >= 400) {
          await batch.commit();
          batch = db.batch();
          ops = 0;
        }
      }
      if (ops > 0) await batch.commit();
    } catch (err) {
      logger.warn(`Failed removing ${uid} from ${collectionName}.${arrayField}:`, err);
    }
  };

  await Promise.all([
    removeFromArrayField("projects", "likedByUserIds", "likesCount"),
    removeFromArrayField("projects", "contributorUids"),
    removeFromArrayField("honest_reviews", "helpfulUserIds", "helpfulCount"),
    removeFromArrayField("academic_resources", "reportedByUids"),
  ]);

  // 6. Delete all user-owned documents across top-level collections
  await Promise.all([
    db.recursiveDelete(db.collection("attendance_cache").doc(uid)).catch(() => {}),
    db.collection("sciwordle_scores").doc(uid).delete().catch(() => {}),
    db.collection("sciwordle_progress").doc(uid).delete().catch(() => {}),
    db.collection("otp_challenges").doc(uid).delete().catch(() => {}),
    deleteDocsByQuery(db, db.collection("follows").where("followerId", "==", uid)).catch(() => {}),
    deleteDocsByQuery(db, db.collection("follows").where("followingId", "==", uid)).catch(() => {}),
    deleteDocsByQuery(db, db.collection("waves").where("senderId", "==", uid)).catch(() => {}),
    deleteDocsByQuery(db, db.collection("waves").where("receiverId", "==", uid)).catch(() => {}),
    deleteDocsByQuery(db, db.collection("notifications").where("uid", "==", uid)).catch(() => {}),
    deleteDocsByQuery(db, db.collection("notifications").where("recipientId", "==", uid)).catch(() => {}),
    deleteDocsByQuery(db, db.collection("notifications").where("senderId", "==", uid)).catch(() => {}),
    deleteDocsByQuery(db, db.collection("roll_claims").where("uid", "==", uid)).catch(() => {}),
    deleteDocsByQuery(db, db.collection("moderator_requests").where("uid", "==", uid)).catch(() => {}),
    deleteDocsByQuery(db, db.collection("assignments").where("teacherId", "==", uid)).catch(() => {}),
    deleteDocsByQuery(db, db.collection("projects").where("ownerId", "==", uid)).catch(() => {}),
    deleteDocsByQuery(db, db.collection("honest_reviews").where("authorAccountId", "==", uid)).catch(() => {}),
    deleteDocsByQuery(db, db.collection("review_reports").where("reporterAccountId", "==", uid)).catch(() => {}),
    deleteDocsByQuery(db, db.collection("academic_resources").where("uploaderUid", "==", uid)).catch(() => {}),
    deleteDocsByQuery(db, db.collection("academic_reports").where("reporterUid", "==", uid)).catch(() => {}),
    deleteDocsByQuery(db, db.collection("campus_chat_reports").where("reporterUid", "==", uid)).catch(() => {}),
    deleteDocsByQuery(db, db.collection("campus_chat_reports").where("senderId", "==", uid)).catch(() => {}),
    deleteDocsByQuery(db, db.collection("user_reports").where("reporterUid", "==", uid)).catch(() => {}),
    deleteDocsByQuery(db, db.collection("user_reports").where("reportedUid", "==", uid)).catch(() => {}),
    deleteDocsByQuery(db, db.collection("public_timetables").where("authorUid", "==", uid)).catch(() => {}),
    deleteDocsByQuery(db, db.collection("university_docs").where("createdBy", "==", uid)).catch(() => {}),
    deleteDocsByQuery(db, db.collection("campus_spark_votes").where("uid", "==", uid)).catch(() => {}),
    deleteDocsByQuery(db, db.collection("quick_transfers").where("sourceUid", "==", uid)).catch(() => {}),
    deleteDocsByQuery(db, db.collection("quick_transfers").where("targetUid", "==", uid)).catch(() => {}),
  ]);

  // 7. Recursively delete users/{uid} and all subcollections (saved_files, workspace, settings, memberships, private, etc.)
  await db.recursiveDelete(db.collection("users").doc(uid)).catch(() => {});

  // 8. Delete Firebase Auth user record
  try {
    await admin.auth().deleteUser(uid);
  } catch (err) {
    if (err?.code !== "auth/user-not-found") {
      logger.warn(`Failed deleting auth user ${uid}:`, err);
    }
  }
}

async function permanentlyDeleteQuickUser(db, uid, userData = {}, options = {}) {
  return permanentlyDeleteUserAccount(db, uid, userData, options);
}

function normalizeQuickUsername(raw) {
  return (raw || "")
    .toString()
    .trim()
    .toLowerCase()
    .replace(/^@+/, "");
}

function validateQuickUsername(username) {
  if (!username || username.length < 3 || username.length > 24) {
    return "Username must be 3 to 24 characters.";
  }
  if (username.includes("..")) {
    return "Username cannot contain consecutive dots.";
  }
  if (!QUICK_USERNAME_REGEX.test(username)) {
    return "Use letters, numbers, '.', '_' or '-' (start & end with letter/number).";
  }
  return null;
}

function generateQuickPassword(length = 8) {
  let out = "";
  for (let i = 0; i < length; i++) {
    out += QUICK_PASSWORD_ALPHABET[crypto.randomInt(0, QUICK_PASSWORD_ALPHABET.length)];
  }
  return out;
}

function hashQuickPasswordScrypt(password, saltHex = null) {
  const salt = saltHex || crypto.randomBytes(16).toString("hex");
  const derived = crypto.scryptSync(password, salt, 64).toString("hex");
  return { salt, hash: derived, alg: "scrypt" };
}

function verifyQuickPassword(password, credData) {
  if (!credData || !password) return false;
  const alg = (credData.hashAlg || "scrypt").toString().toLowerCase();
  const storedHash = (credData.passwordHash || "").toString();
  const salt = (credData.passwordSalt || "").toString();

  if (storedHash && salt) {
    if (alg === "sha256") {
      const candidate = crypto.createHash("sha256").update(`${salt}:${password}`).digest("hex");
      const a = Buffer.from(candidate, "hex");
      const b = Buffer.from(storedHash, "hex");
      return a.length === b.length && crypto.timingSafeEqual(a, b);
    }
    const candidate = crypto.scryptSync(password, salt, 64).toString("hex");
    const a = Buffer.from(candidate, "hex");
    const b = Buffer.from(storedHash, "hex");
    return a.length === b.length && crypto.timingSafeEqual(a, b);
  }

  if (typeof credData.quickPassword === "string" && credData.quickPassword.length > 0) {
    return credData.quickPassword === password;
  }
  return false;
}

function buildUsernameSeed(displayName, email) {
  const emailPrefix = (email || "").split("@")[0] || "";
  const raw = (emailPrefix || displayName || "student")
    .toLowerCase()
    .replace(/[^a-z0-9._-]+/g, "_")
    .replace(/^[._-]+|[._-]+$/g, "")
    .replace(/\.{2,}/g, ".");
  let base = raw.slice(0, 16);
  if (base.length < 3) {
    base = `user_${base}`.replace(/[^a-z0-9_]/g, "");
  }
  if (!/^[a-z0-9]/.test(base)) base = `u${base}`;
  if (!/[a-z0-9]$/.test(base)) base = `${base}0`;
  return base.slice(0, 18);
}

exports.quickAuthApi = onRequest(
  {
    region: "us-central1",
    cors: true,
  },
  async (req, res) => {
    if (req.method !== "POST") {
      res.status(405).json({ ok: false, error: "Method not allowed" });
      return;
    }

    try {
      const db = admin.firestore();
      const body = req.body && typeof req.body === "object" ? req.body : {};
      const action = (body.action || "").toString().trim();

      if (action === "check_username") {
        const username = normalizeQuickUsername(body.username);
        const validationError = validateQuickUsername(username);
        if (validationError) {
          res.json({ ok: true, available: false, username, error: validationError });
          return;
        }
        let callerUid = null;
        if ((req.headers.authorization || "").startsWith("Bearer ")) {
          try {
            const decoded = await verifyBearerToken(req);
            callerUid = decoded.uid;
          } catch (_) {}
        }
        const snap = await db.collection("usernames").doc(username).get();
        const available = !snap.exists || (callerUid && snap.data()?.uid === callerUid);
        res.json({
          ok: true,
          available,
          username,
          error: available ? null : "Username is already taken.",
        });
        return;
      }

      if (action === "quick_login") {
        const username = normalizeQuickUsername(body.username);
        const password = (body.password || "").toString();
        if (!username || !password) {
          res.status(400).json({ ok: false, error: "Username and password are required." });
          return;
        }

        const usernameSnap = await db.collection("usernames").doc(username).get();
        if (!usernameSnap.exists) {
          res.status(401).json({ ok: false, error: "Invalid username or password." });
          return;
        }
        const uid = (usernameSnap.data()?.uid || "").toString().trim();
        if (!uid) {
          res.status(401).json({ ok: false, error: "Invalid username or password." });
          return;
        }

        const userRef = db.collection("users").doc(uid);
        const credRef = userRef.collection("private").doc("quick_auth");
        const [userSnap, credSnap] = await Promise.all([userRef.get(), credRef.get()]);

        const userData = userSnap.exists ? (userSnap.data() || {}) : {};
        if (isUserBlockedData(userData)) {
          res.status(403).json({
            ok: false,
            error: "Your account is currently suspended or banned.",
          });
          return;
        }

        if (isQuickAccountExpiredData(userData)) {
          let hasGoogle = false;
          try {
            const authRec = await admin.auth().getUser(uid);
            hasGoogle = (authRec.providerData || []).some(
              (p) => p.providerId === "google.com"
            );
          } catch (_) {}

          if (hasGoogle) {
            await userRef.set(
              {
                authProvider: "google",
                isTempQuickAccount: false,
                quickExpiresAt: admin.firestore.FieldValue.delete(),
                tempCreatedAt: admin.firestore.FieldValue.delete(),
              },
              { merge: true }
            );
          } else {
            await permanentlyDeleteQuickUser(db, uid, userData);
            res.status(401).json({
              ok: false,
              error:
                "This temporary Quick Login account expired after 24 hours and was permanently deleted.",
            });
            return;
          }
        }

        if (!credSnap.exists || !verifyQuickPassword(password, credSnap.data())) {
          res.status(401).json({ ok: false, error: "Invalid username or password." });
          return;
        }

        await userRef.set(
          { lastSeen: admin.firestore.FieldValue.serverTimestamp() },
          { merge: true }
        );

        const customToken = await admin.auth().createCustomToken(uid);
        res.json({
          ok: true,
          customToken,
          uid,
          username,
        });
        return;
      }

      if (action === "quick_join") {
        const username = normalizeQuickUsername(body.username);
        const password = (body.password || "").toString();
        const rawDisplayName = (body.displayName || "").toString().trim();
        const displayName = rawDisplayName.length > 0 ? rawDisplayName.slice(0, 40) : username;

        const usernameError = validateQuickUsername(username);
        if (usernameError) {
          res.status(400).json({ ok: false, error: usernameError });
          return;
        }
        if (password.length < 4 || password.length > 64 || password.trim().length === 0) {
          res.status(400).json({ ok: false, error: "Password must be 4 to 64 characters." });
          return;
        }

        const existingSnap = await db.collection("usernames").doc(username).get();
        if (existingSnap.exists) {
          res.status(409).json({ ok: false, error: "Username is already taken. Try another one." });
          return;
        }

        const syntheticEmail = `${username}.${crypto.randomBytes(4).toString("hex")}@quick.utopia.app`;
        const authUser = await admin.auth().createUser({
          email: syntheticEmail,
          password,
          displayName,
        });

        const uid = authUser.uid;
        const { salt, hash, alg } = hashQuickPasswordScrypt(password);
        const expiresAt = admin.firestore.Timestamp.fromMillis(
          Date.now() + QUICK_TEMP_TTL_MS
        );

        try {
          await db.runTransaction(async (tx) => {
            const unameRef = db.collection("usernames").doc(username);
            const unameSnap = await tx.get(unameRef);
            if (unameSnap.exists) {
              const err = new Error("Username is already taken. Try another one.");
              err.status = 409;
              throw err;
            }
            const userRef = db.collection("users").doc(uid);
            const credRef = userRef.collection("private").doc("quick_auth");
            const now = admin.firestore.FieldValue.serverTimestamp();

            tx.set(unameRef, {
              uid,
              username,
              createdAt: now,
              updatedAt: now,
            });
            tx.set(
              userRef,
              {
                displayName,
                email: "",
                quickUsername: username,
                hasQuickCredentials: true,
                authProvider: "quick",
                isTempQuickAccount: true,
                tempCreatedAt: now,
                quickExpiresAt: expiresAt,
                createdAt: now,
                lastSeen: now,
                updatedAt: now,
              },
              { merge: true }
            );
            tx.set(credRef, {
              username,
              usernameLower: username,
              quickPassword: password,
              passwordHash: hash,
              passwordSalt: salt,
              hashAlg: alg,
              createdAt: now,
              updatedAt: now,
            });
          });
        } catch (txErr) {
          await admin.auth().deleteUser(uid).catch(() => {});
          throw txErr;
        }

        const customToken = await admin.auth().createCustomToken(uid);
        res.json({
          ok: true,
          customToken,
          uid,
          username,
        });
        return;
      }

      // Authenticated actions below
      const decoded = await verifyBearerToken(req);
      const uid = decoded.uid;
      const userRef = db.collection("users").doc(uid);
      const credRef = userRef.collection("private").doc("quick_auth");

      if (action === "ensure_credentials") {
        const existingCred = await credRef.get();
        if (existingCred.exists) {
          const data = existingCred.data() || {};
          const existingUsername = normalizeQuickUsername(data.usernameLower || data.username);
          const existingPw = (data.quickPassword || "").toString();
          if (existingUsername && existingPw) {
            // Ensure username mapping & public quickUsername field exist
            const unameRef = db.collection("usernames").doc(existingUsername);
            const unameSnap = await unameRef.get();
            if (!unameSnap.exists) {
              await unameRef.set({
                uid,
                username: existingUsername,
                createdAt: admin.firestore.FieldValue.serverTimestamp(),
                updatedAt: admin.firestore.FieldValue.serverTimestamp(),
              });
            }
            await userRef.set(
              { quickUsername: existingUsername, hasQuickCredentials: true },
              { merge: true }
            );
            res.json({
              ok: true,
              username: existingUsername,
              password: existingPw,
              created: false,
            });
            return;
          }
        }

        const userSnap = await userRef.get();
        const userData = userSnap.exists ? (userSnap.data() || {}) : {};
        const seed = buildUsernameSeed(
          userData.displayName || decoded.name || "",
          userData.email || decoded.email || ""
        );
        const generatedPassword = generateQuickPassword(8);
        const { salt, hash, alg } = hashQuickPasswordScrypt(generatedPassword);

        let assignedUsername = null;
        for (let attempt = 0; attempt < 12; attempt++) {
          const suffix = attempt === 0 ? "" : `_${crypto.randomInt(100, 9999)}`;
          const candidate = `${seed.slice(0, 24 - suffix.length)}${suffix}`;
          if (validateQuickUsername(candidate) !== null) continue;
          try {
            await db.runTransaction(async (tx) => {
              const credNow = await tx.get(credRef);
              if (credNow.exists && credNow.data()?.usernameLower && credNow.data()?.quickPassword) {
                assignedUsername = credNow.data().usernameLower;
                return;
              }
              const unameRef = db.collection("usernames").doc(candidate);
              const unameSnap = await tx.get(unameRef);
              if (unameSnap.exists && unameSnap.data()?.uid !== uid) {
                const err = new Error("CONFLICT");
                err.isConflict = true;
                throw err;
              }
              const now = admin.firestore.FieldValue.serverTimestamp();
              tx.set(unameRef, {
                uid,
                username: candidate,
                createdAt: now,
                updatedAt: now,
              });
              tx.set(
                userRef,
                {
                  quickUsername: candidate,
                  hasQuickCredentials: true,
                  updatedAt: now,
                },
                { merge: true }
              );
              tx.set(credRef, {
                username: candidate,
                usernameLower: candidate,
                quickPassword: generatedPassword,
                passwordHash: hash,
                passwordSalt: salt,
                hashAlg: alg,
                createdAt: now,
                updatedAt: now,
              });
              assignedUsername = candidate;
            });
            if (assignedUsername) break;
          } catch (err) {
            if (!err.isConflict) throw err;
          }
        }

        if (!assignedUsername) {
          throw new Error("Could not allocate a unique username. Please try again.");
        }

        const finalCred = (await credRef.get()).data() || {};
        res.json({
          ok: true,
          username: finalCred.usernameLower || assignedUsername,
          password: finalCred.quickPassword || generatedPassword,
          created: true,
        });
        return;
      }

      if (action === "update_credentials") {
        const nextUsername = normalizeQuickUsername(body.username);
        const rawPassword = body.password !== undefined && body.password !== null
          ? body.password.toString()
          : null;

        const usernameError = validateQuickUsername(nextUsername);
        if (usernameError) {
          res.status(400).json({ ok: false, error: usernameError });
          return;
        }
        if (rawPassword !== null && rawPassword.length > 0) {
          if (rawPassword.length < 4 || rawPassword.length > 64 || rawPassword.trim().length === 0) {
            res.status(400).json({ ok: false, error: "Password must be 4 to 64 characters." });
            return;
          }
        }

        await db.runTransaction(async (tx) => {
          const [credSnap, newUnameSnap] = await Promise.all([
            tx.get(credRef),
            tx.get(db.collection("usernames").doc(nextUsername)),
          ]);

          if (newUnameSnap.exists && newUnameSnap.data()?.uid !== uid) {
            const err = new Error("That username is already taken. Please choose another.");
            err.status = 409;
            throw err;
          }

          const oldCred = credSnap.exists ? (credSnap.data() || {}) : {};
          const oldUsername = normalizeQuickUsername(oldCred.usernameLower || oldCred.username);
          const now = admin.firestore.FieldValue.serverTimestamp();

          if (oldUsername && oldUsername !== nextUsername) {
            const oldRef = db.collection("usernames").doc(oldUsername);
            const oldSnap = await tx.get(oldRef);
            if (oldSnap.exists && oldSnap.data()?.uid === uid) {
              tx.delete(oldRef);
            }
          }

          tx.set(
            db.collection("usernames").doc(nextUsername),
            {
              uid,
              username: nextUsername,
              createdAt: newUnameSnap.exists
                ? (newUnameSnap.data()?.createdAt || now)
                : now,
              updatedAt: now,
            },
            { merge: true }
          );

          tx.set(
            userRef,
            {
              quickUsername: nextUsername,
              hasQuickCredentials: true,
              updatedAt: now,
            },
            { merge: true }
          );

          const effectivePassword =
            rawPassword !== null && rawPassword.length > 0
              ? rawPassword
              : (oldCred.quickPassword || generateQuickPassword(8));

          const credUpdate = {
            username: nextUsername,
            usernameLower: nextUsername,
            updatedAt: now,
          };

          if (
            (rawPassword !== null && rawPassword.length > 0) ||
            !oldCred.passwordHash
          ) {
            const { salt, hash, alg } = hashQuickPasswordScrypt(effectivePassword);
            credUpdate.quickPassword = effectivePassword;
            credUpdate.passwordHash = hash;
            credUpdate.passwordSalt = salt;
            credUpdate.hashAlg = alg;
          }

          tx.set(credRef, credUpdate, { merge: true });
        });

        res.json({ ok: true, username: nextUsername });
        return;
      }

      if (action === "complete_google_link") {
        const authUser = await admin.auth().getUser(uid);
        const googleProvider = (authUser.providerData || []).find(
          (p) => p.providerId === "google.com"
        );
        if (!googleProvider) {
          res.status(400).json({
            ok: false,
            error: "Google provider is not linked to this account yet.",
          });
          return;
        }

        const googleEmail = (googleProvider.email || authUser.email || "").trim();
        const userSnap = await userRef.get();
        const userData = userSnap.exists ? (userSnap.data() || {}) : {};
        const currentAuthEmail = (authUser.email || "").trim().toLowerCase();

        const authUpdates = {};
        if (
          googleEmail &&
          (currentAuthEmail.endsWith("@quick.utopia.app") || !currentAuthEmail)
        ) {
          authUpdates.email = googleEmail;
          authUpdates.emailVerified = true;
        }
        if (googleProvider.displayName && !userData.displayName && !authUser.displayName) {
          authUpdates.displayName = googleProvider.displayName;
        }
        if (googleProvider.photoURL && !userData.photoUrl && !authUser.photoURL) {
          authUpdates.photoURL = googleProvider.photoURL;
        }
        if (Object.keys(authUpdates).length > 0) {
          try {
            await admin.auth().updateUser(uid, authUpdates);
          } catch (updateErr) {
            logger.warn(`complete_google_link updateUser partial fail for ${uid}:`, updateErr);
          }
        }

        const now = admin.firestore.FieldValue.serverTimestamp();
        const profileUpdate = {
          authProvider: "google",
          isTempQuickAccount: false,
          quickExpiresAt: admin.firestore.FieldValue.delete(),
          tempCreatedAt: admin.firestore.FieldValue.delete(),
          linkedGoogleAt: now,
          updatedAt: now,
        };
        if (googleEmail) {
          profileUpdate.email = googleEmail;
        }
        if (!userData.displayName && googleProvider.displayName) {
          profileUpdate.displayName = googleProvider.displayName;
        }
        if (!userData.photoUrl && googleProvider.photoURL) {
          profileUpdate.photoUrl = googleProvider.photoURL;
        }

        await userRef.set(profileUpdate, { merge: true });
        res.json({
          ok: true,
          uid,
          email: googleEmail,
        });
        return;
      }

      if (action === "create_transfer_token") {
        const [authUser, userSnap] = await Promise.all([
          admin.auth().getUser(uid),
          userRef.get(),
        ]);
        const userData = userSnap.exists ? (userSnap.data() || {}) : {};
        if (isUserBlockedData(userData)) {
          res.status(403).json({
            ok: false,
            error: "Your account is currently suspended or banned.",
          });
          return;
        }

        const hasGoogle = (authUser.providerData || []).some(
          (p) => p.providerId === "google.com"
        );
        const isQuick =
          !hasGoogle &&
          (userData.authProvider === "quick" ||
            userData.isTempQuickAccount === true ||
            (authUser.email || "").toLowerCase().endsWith("@quick.utopia.app"));
        if (!isQuick) {
          res.status(400).json({
            ok: false,
            error: "Only Quick Login accounts can initiate a transfer.",
          });
          return;
        }

        const token = crypto.randomBytes(24).toString("hex");
        const nowMs = Date.now();
        await db.collection("quick_transfers").doc(token).set({
          sourceUid: uid,
          used: false,
          createdAt: admin.firestore.Timestamp.fromMillis(nowMs),
          expiresAt: admin.firestore.Timestamp.fromMillis(nowMs + 10 * 60 * 1000),
        });

        res.json({ ok: true, transferToken: token });
        return;
      }

      if (action === "execute_google_transfer") {
        const transferToken = (body.transferToken || "").toString().trim();
        if (!transferToken) {
          res.status(400).json({ ok: false, error: "Transfer token is required." });
          return;
        }

        const targetAuthUser = await admin.auth().getUser(uid);
        const targetGoogle = (targetAuthUser.providerData || []).find(
          (p) => p.providerId === "google.com"
        );
        if (!targetGoogle && (targetAuthUser.email || "").toLowerCase().endsWith("@quick.utopia.app")) {
          res.status(400).json({
            ok: false,
            error: "Sign in with your Google account to complete the transfer.",
          });
          return;
        }

        const transferRef = db.collection("quick_transfers").doc(transferToken);
        const sourceUid = await db.runTransaction(async (tx) => {
          const snap = await tx.get(transferRef);
          if (!snap.exists) {
            const err = new Error("Transfer request not found or expired.");
            err.status = 404;
            throw err;
          }
          const data = snap.data() || {};
          if (data.used === true) {
            const err = new Error("Transfer request has already been used.");
            err.status = 409;
            throw err;
          }
          const expMs = typeof data.expiresAt?.toMillis === "function"
            ? data.expiresAt.toMillis()
            : 0;
          if (expMs <= Date.now()) {
            const err = new Error("Transfer request expired. Please try again.");
            err.status = 410;
            throw err;
          }
          tx.update(transferRef, {
            used: true,
            targetUid: uid,
            usedAt: admin.firestore.FieldValue.serverTimestamp(),
          });
          return (data.sourceUid || "").toString().trim();
        });

        if (!sourceUid || sourceUid === uid) {
          // Same user somehow; just upgrade in place.
          const googleEmail = (targetGoogle?.email || targetAuthUser.email || "").trim();
          await userRef.set(
            {
              authProvider: "google",
              isTempQuickAccount: false,
              quickExpiresAt: admin.firestore.FieldValue.delete(),
              tempCreatedAt: admin.firestore.FieldValue.delete(),
              linkedGoogleAt: admin.firestore.FieldValue.serverTimestamp(),
              ...(googleEmail ? { email: googleEmail } : {}),
            },
            { merge: true }
          );
          res.json({ ok: true, targetUid: uid, transferred: false });
          return;
        }

        const sourceUserRef = db.collection("users").doc(sourceUid);
        const sourceCredRef = sourceUserRef.collection("private").doc("quick_auth");
        const [sourceSnap, targetSnap, sourceCredSnap, targetCredSnap] = await Promise.all([
          sourceUserRef.get(),
          userRef.get(),
          sourceCredRef.get(),
          credRef.get(),
        ]);

        const sourceData = sourceSnap.exists ? (sourceSnap.data() || {}) : {};
        const targetData = targetSnap.exists ? (targetSnap.data() || {}) : {};
        const now = admin.firestore.FieldValue.serverTimestamp();

        // Copy missing profile preferences & metadata without overwriting target's security/Google fields
        const transferableKeys = [
          "selectedUniversityId",
          "universityId",
          "universityName",
          "branch",
          "rollNumber",
          "bio",
          "instagramId",
          "githubId",
          "discordId",
          "letterboxdId",
          "websiteUrl",
          "themeAccent",
          "appearancePrefs",
          "displayName",
          "photoUrl",
        ];
        const targetPatch = {
          authProvider: "google",
          isTempQuickAccount: false,
          quickExpiresAt: admin.firestore.FieldValue.delete(),
          tempCreatedAt: admin.firestore.FieldValue.delete(),
          transferredFromQuickUid: sourceUid,
          linkedGoogleAt: now,
          updatedAt: now,
        };
        const targetEmail = (targetGoogle?.email || targetAuthUser.email || targetData.email || "").trim();
        if (targetEmail && !targetData.email) {
          targetPatch.email = targetEmail;
        }
        for (const key of transferableKeys) {
          const existingVal = targetData[key];
          const isMissing =
            existingVal === undefined ||
            existingVal === null ||
            (typeof existingVal === "string" && existingVal.trim() === "");
          if (isMissing && sourceData[key] !== undefined && sourceData[key] !== null) {
            targetPatch[key] = sourceData[key];
          }
        }

        // Transfer quick credentials if target has none
        let transferredUsername = "";
        if (!targetCredSnap.exists && sourceCredSnap.exists) {
          const sCred = sourceCredSnap.data() || {};
          const sUname = normalizeQuickUsername(sCred.usernameLower || sCred.username || sourceData.quickUsername);
          if (sUname) {
            transferredUsername = sUname;
            targetPatch.quickUsername = sUname;
            targetPatch.hasQuickCredentials = true;
            await credRef.set({ ...sCred, updatedAt: now }, { merge: true });
            await db.collection("usernames").doc(sUname).set(
              { uid, username: sUname, updatedAt: now },
              { merge: true }
            );
          }
        }

        await userRef.set(targetPatch, { merge: true });

        // Copy subcollections from sourceUid -> targetUid
        const subcollections = ["saved_files", "workspace", "items", "settings", "memberships"];
        for (const sub of subcollections) {
          await copySubcollectionDocs(
            sourceUserRef.collection(sub),
            userRef.collection(sub)
          );
        }
        await copySubcollectionDocs(
          db.collection("attendance_cache").doc(sourceUid).collection("records"),
          db.collection("attendance_cache").doc(uid).collection("records")
        );

        // Migrate sciwordle progress/scores if target doesn't have them
        const [srcScore, dstScore, srcProg, dstProg] = await Promise.all([
          db.collection("sciwordle_scores").doc(sourceUid).get(),
          db.collection("sciwordle_scores").doc(uid).get(),
          db.collection("sciwordle_progress").doc(sourceUid).get(),
          db.collection("sciwordle_progress").doc(uid).get(),
        ]);
        if (srcScore.exists && !dstScore.exists) {
          await db.collection("sciwordle_scores").doc(uid).set(srcScore.data(), { merge: true });
        }
        if (srcProg.exists && !dstProg.exists) {
          await db.collection("sciwordle_progress").doc(uid).set(srcProg.data(), { merge: true });
        }

        // Permanently delete old Quick Login account
        await permanentlyDeleteQuickUser(db, sourceUid, sourceData, {
          skipUsername: transferredUsername,
        });

        res.json({
          ok: true,
          targetUid: uid,
          deletedSourceUid: sourceUid,
          transferred: true,
        });
        return;
      }

      if (action === "cleanup_expired_self") {
        const [authUser, userSnap] = await Promise.all([
          admin.auth().getUser(uid),
          userRef.get(),
        ]);
        const userData = userSnap.exists ? (userSnap.data() || {}) : {};
        const hasGoogle = (authUser.providerData || []).some(
          (p) => p.providerId === "google.com"
        );
        if (hasGoogle) {
          await userRef.set(
            {
              authProvider: "google",
              isTempQuickAccount: false,
              quickExpiresAt: admin.firestore.FieldValue.delete(),
              tempCreatedAt: admin.firestore.FieldValue.delete(),
            },
            { merge: true }
          );
          res.json({ ok: true, deleted: false });
          return;
        }
        if (isQuickAccountExpiredData(userData)) {
          await permanentlyDeleteQuickUser(db, uid, userData);
          res.json({ ok: true, deleted: true });
          return;
        }
        res.json({ ok: true, deleted: false });
        return;
      }

      if (action === "delete_account") {
        const userSnap = await userRef.get();
        const userData = userSnap.exists ? (userSnap.data() || {}) : {};
        await permanentlyDeleteUserAccount(db, uid, userData);
        res.json({ ok: true, deletedUid: uid });
        return;
      }

      res.status(400).json({ ok: false, error: `Unknown action: ${action}` });
    } catch (err) {
      const status = err.status || 500;
      logger.error("quickAuthApi error:", err);
      res.status(status).json({
        ok: false,
        error: err.message || "Internal server error",
      });
    }
  }
);

exports.cleanupExpiredQuickAccounts = onSchedule(
  {
    schedule: "every 30 minutes",
    region: "us-central1",
  },
  async () => {
    const db = admin.firestore();
    const now = admin.firestore.Timestamp.now();
    const expiredSnap = await db
      .collection("users")
      .where("quickExpiresAt", "<=", now)
      .limit(100)
      .get();

    if (expiredSnap.empty) return;

    let deletedCount = 0;
    for (const doc of expiredSnap.docs) {
      const userData = doc.data() || {};
      if (userData.isTempQuickAccount !== true || userData.authProvider === "google") {
        continue;
      }
      try {
        const authUser = await admin.auth().getUser(doc.id).catch(() => null);
        const hasGoogle = (authUser?.providerData || []).some(
          (p) => p.providerId === "google.com"
        );
        if (hasGoogle) {
          await doc.ref.set(
            {
              authProvider: "google",
              isTempQuickAccount: false,
              quickExpiresAt: admin.firestore.FieldValue.delete(),
              tempCreatedAt: admin.firestore.FieldValue.delete(),
            },
            { merge: true }
          );
          continue;
        }
        await permanentlyDeleteQuickUser(db, doc.id, userData);
        deletedCount++;
      } catch (err) {
        logger.error(`Failed deleting expired quick user ${doc.id}:`, err);
      }
    }

    if (deletedCount > 0) {
      logger.info(`cleanupExpiredQuickAccounts permanently deleted ${deletedCount} account(s).`);
    }
  }
);



