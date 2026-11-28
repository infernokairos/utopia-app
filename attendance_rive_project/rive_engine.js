/**
 * Utopia Attendance Rive Vector Physics & State Machine Engine
 * 
 * Implements Rive Artboard rendering, multi-layer state machines,
 * spring-damped liquid physics, and real-time interactive input bindings.
 */

class RiveAttendanceEngine {
  constructor(canvas, options = {}) {
    this.canvas = canvas;
    this.ctx = canvas.getContext('2d');
    this.dpr = window.devicePixelRatio || 1;
    this.options = options;

    // State Machine Inputs
    this.inputs = {
      AttendancePct: 78.4,
      TargetPct: 75.0,
      TiltX: 0.0,
      TiltY: 0.0,
      BunkCount: 0,
      AttendCount: 0,
      IsSyncing: false,
      PortalDown: false,
      IsHovered: false,
      IsPressed: false,
      ActiveTab: 0,
      ThemeDark: true
    };

    // Smooth Display Variables (Interpolated)
    this.displayPct = this.inputs.AttendancePct;
    this.displayTarget = this.inputs.TargetPct;
    this.currentTilt = 0;
    this.tiltVelocity = 0;
    this.targetTilt = 0;
    this.sloshEnergy = 0;
    this.wavePhase1 = 0;
    this.wavePhase2 = 0;
    this.syncSpinPhase = 0;

    // Bubbles Particle Pool
    this.bubbles = [];
    this.initBubbles(24);

    // Ripple Emitter Pool
    this.ripples = [];

    // Artboard Mode: 'hero' | 'whatif' | 'subject' | 'dock' | 'full'
    this.activeArtboard = options.initialArtboard || 'hero';

    // Touch / Pointer Tracking
    this.pointer = { x: 0, y: 0, isDown: false, dragStartX: 0 };
    this.bindPointerEvents();

    // Loop Timing
    this.lastTime = performance.now();
    this.isRunning = true;
    this.tick = this.tick.bind(this);
    requestAnimationFrame(this.tick);
  }

  resize() {
    const rect = this.canvas.getBoundingClientRect();
    this.canvas.width = rect.width * this.dpr;
    this.canvas.height = rect.height * this.dpr;
    this.ctx.resetTransform();
    this.ctx.scale(this.dpr, this.dpr);
    this.width = rect.width;
    this.height = rect.height;
  }

  initBubbles(count) {
    this.bubbles = [];
    for (let i = 0; i < count; i++) {
      this.bubbles.push({
        x: Math.random(),
        y: Math.random(),
        radius: 1.5 + Math.random() * 3.5,
        speed: 0.003 + Math.random() * 0.008,
        drift: (Math.random() - 0.5) * 0.002,
        opacity: 0.2 + Math.random() * 0.6
      });
    }
  }

  bindPointerEvents() {
    const c = this.canvas;
    const updatePointer = (e) => {
      const rect = c.getBoundingClientRect();
      const clientX = e.clientX || (e.touches && e.touches[0].clientX);
      const clientY = e.clientY || (e.touches && e.touches[0].clientY);
      this.pointer.x = clientX - rect.left;
      this.pointer.y = clientY - rect.top;
    };

    c.addEventListener('mouseenter', () => {
      this.inputs.IsHovered = true;
    });

    c.addEventListener('mouseleave', () => {
      this.inputs.IsHovered = false;
      this.pointer.isDown = false;
      this.targetTilt = 0;
    });

    c.addEventListener('mousedown', (e) => {
      this.pointer.isDown = true;
      updatePointer(e);
      this.pointer.dragStartX = this.pointer.x;
      this.inputs.IsPressed = true;
      this.triggerTap(this.pointer.x, this.pointer.y);
    });

    c.addEventListener('mousemove', (e) => {
      updatePointer(e);
      if (this.pointer.isDown) {
        const deltaX = (this.pointer.x - this.pointer.dragStartX) / (this.width || 300);
        this.targetTilt = Math.max(-0.6, Math.min(0.6, deltaX * 1.5));
      } else {
        const normX = ((this.pointer.x / (this.width || 300)) - 0.5) * 2;
        this.targetTilt = normX * 0.18;
      }
    });

    window.addEventListener('mouseup', () => {
      this.pointer.isDown = false;
      this.inputs.IsPressed = false;
      this.targetTilt = 0;
    });

    // Touch Support
    c.addEventListener('touchstart', (e) => {
      this.pointer.isDown = true;
      updatePointer(e);
      this.pointer.dragStartX = this.pointer.x;
      this.triggerTap(this.pointer.x, this.pointer.y);
    }, { passive: true });

    c.addEventListener('touchmove', (e) => {
      updatePointer(e);
      if (this.pointer.isDown) {
        const deltaX = (this.pointer.x - this.pointer.dragStartX) / (this.width || 300);
        this.targetTilt = Math.max(-0.6, Math.min(0.6, deltaX * 1.5));
      }
    }, { passive: true });

    c.addEventListener('touchend', () => {
      this.pointer.isDown = false;
      this.targetTilt = 0;
    });
  }

  triggerTap(x, y) {
    this.sloshEnergy = Math.min(1.0, this.sloshEnergy + 0.55);
    this.ripples.push({
      x,
      y,
      radius: 4,
      maxRadius: 80,
      opacity: 0.8
    });
  }

  setArtboard(name) {
    this.activeArtboard = name;
  }

  setInput(name, value) {
    if (this.inputs.hasOwnProperty(name)) {
      this.inputs[name] = value;
    }
  }

  // Color Palette computation based on Utopia's 3-tier attendance rules
  getThemePalette() {
    const isDark = this.inputs.ThemeDark;
    const pct = this.displayPct;
    const target = this.inputs.TargetPct;

    let primaryColor, glowColor, badgeBg, mood;

    if (this.inputs.PortalDown) {
      primaryColor = '#F43F5E';
      glowColor = 'rgba(244, 63, 94, 0.35)';
      badgeBg = 'rgba(244, 63, 94, 0.15)';
      mood = 'offline';
    } else if (pct >= target) {
      primaryColor = '#10B981'; // Emerald Safe
      glowColor = 'rgba(16, 185, 129, 0.3)';
      badgeBg = 'rgba(16, 185, 129, 0.15)';
      mood = 'safe';
    } else if (pct >= 65) {
      primaryColor = '#F59E0B'; // Amber Warning
      glowColor = 'rgba(245, 158, 11, 0.3)';
      badgeBg = 'rgba(245, 158, 11, 0.15)';
      mood = 'warning';
    } else {
      primaryColor = '#EF4444'; // Crimson Danger
      glowColor = 'rgba(239, 68, 68, 0.35)';
      badgeBg = 'rgba(239, 68, 68, 0.15)';
      mood = 'danger';
    }

    return {
      isDark,
      bg: isDark ? '#0F172A' : '#F8FAFC',
      cardBg: isDark ? 'rgba(30, 41, 59, 0.7)' : 'rgba(255, 255, 255, 0.85)',
      cardBorder: isDark ? 'rgba(255, 255, 255, 0.08)' : 'rgba(0, 0, 0, 0.06)',
      textPrimary: isDark ? '#F1F5F9' : '#0F172A',
      textSecondary: isDark ? '#94A3B8' : '#64748B',
      primary: primaryColor,
      glow: glowColor,
      badgeBg: badgeBg,
      mood: mood,
      targetColor: isDark ? 'rgba(255, 255, 255, 0.45)' : 'rgba(0, 0, 0, 0.4)'
    };
  }

  stepPhysics(dt) {
    // Smooth lerp for percentage rollup
    const pctDiff = this.inputs.AttendancePct - this.displayPct;
    this.displayPct += pctDiff * Math.min(1.0, dt * 7.5);

    // Spring physics for tilt slosh: F = -k*x - c*v
    const displacement = this.targetTilt - this.currentTilt;
    const springForce = displacement * 42.0;
    const dampingForce = -this.tiltVelocity * 6.5;
    const accel = springForce + dampingForce;

    this.tiltVelocity += accel * dt;
    this.currentTilt += this.tiltVelocity * dt;

    // Slosh agitation decay
    const motionImpulse = Math.abs(this.tiltVelocity) * 0.9 + Math.abs(displacement) * 0.6;
    this.sloshEnergy = (this.sloshEnergy * Math.exp(-3.5 * dt) + motionImpulse * 0.15);
    this.sloshEnergy = Math.max(0.0, Math.min(1.0, this.sloshEnergy));

    // Wave phases
    const waveSpeed = this.inputs.IsSyncing ? 6.5 : (1.8 + this.sloshEnergy * 3.5);
    this.wavePhase1 += dt * waveSpeed;
    this.wavePhase2 += dt * (waveSpeed * 1.35);

    if (this.inputs.IsSyncing) {
      this.syncSpinPhase += dt * 4.0;
    }

    // Step ripples
    for (let i = this.ripples.length - 1; i >= 0; i--) {
      const r = this.ripples[i];
      r.radius += dt * 140;
      r.opacity -= dt * 1.2;
      if (r.opacity <= 0) {
        this.ripples.splice(i, 1);
      }
    }
  }

  tick(time) {
    if (!this.isRunning) return;
    const dt = Math.min(0.05, (time - this.lastTime) / 1000.0);
    this.lastTime = time;

    this.stepPhysics(dt);
    this.render();

    requestAnimationFrame(this.tick);
  }

  render() {
    this.resize();
    const ctx = this.ctx;
    const w = this.width;
    const h = this.height;
    const p = this.getThemePalette();

    ctx.clearRect(0, 0, w, h);

    switch (this.activeArtboard) {
      case 'whatif':
        this.renderWhatIfArtboard(ctx, w, h, p);
        break;
      case 'subject':
        this.renderSubjectArtboard(ctx, w, h, p);
        break;
      case 'dock':
        this.renderDockArtboard(ctx, w, h, p);
        break;
      case 'full':
        this.renderFullScreenArtboard(ctx, w, h, p);
        break;
      case 'hero':
      default:
        this.renderHeroArtboard(ctx, w, h, p);
        break;
    }
  }

  // ─────────────────────────────────────────────────────────────
  // ARTBOARD 1: ATTENDANCE HERO VESSEL (Minimal Liquid Glass)
  // ─────────────────────────────────────────────────────────────
  renderHeroArtboard(ctx, w, h, p) {
    const cardW = Math.min(w * 0.92, 380);
    const cardH = Math.min(h * 0.88, 280);
    const cardX = (w - cardW) / 2;
    const cardY = (h - cardH) / 2;
    const radius = 28;

    // Ambient Outer Glow behind vessel
    ctx.save();
    const glowGrad = ctx.createRadialGradient(
      cardX + cardW / 2, cardY + cardH * 0.6, 20,
      cardX + cardW / 2, cardY + cardH * 0.6, cardW * 0.75
    );
    glowGrad.addColorStop(0, p.glow);
    glowGrad.addColorStop(1, 'transparent');
    ctx.fillStyle = glowGrad;
    ctx.beginPath();
    ctx.roundRect(cardX - 20, cardY - 20, cardW + 40, cardH + 40, radius + 12);
    ctx.fill();
    ctx.restore();

    // Card Outer Boundary
    ctx.save();
    ctx.beginPath();
    ctx.roundRect(cardX, cardY, cardW, cardH, radius);
    ctx.clip();

    // Card Background
    ctx.fillStyle = p.cardBg;
    ctx.fillRect(cardX, cardY, cardW, cardH);

    // Liquid Simulation Layer
    const fillRatio = Math.max(0.04, Math.min(0.96, this.displayPct / 100.0));
    const liquidBaseY = cardY + cardH - (cardH * fillRatio);
    const waveAmp = 4 + (this.sloshEnergy * 14.0);
    const tiltOffset = this.currentTilt * (cardW * 0.35);

    // Liquid Gradient
    const liquidGrad = ctx.createLinearGradient(cardX, liquidBaseY, cardX, cardY + cardH);
    liquidGrad.addColorStop(0, p.primary);
    liquidGrad.addColorStop(0.3, p.primary + 'CC');
    liquidGrad.addColorStop(1, p.primary + '55');

    // Draw Back Wave (harmonic secondary wave)
    ctx.save();
    ctx.beginPath();
    ctx.moveTo(cardX, cardY + cardH);
    for (let x = 0; x <= cardW; x += 6) {
      const normX = x / cardW;
      const wave = Math.sin(normX * Math.PI * 3 + this.wavePhase2) * (waveAmp * 0.6);
      const tilt = (normX - 0.5) * tiltOffset;
      const y = liquidBaseY + wave + tilt - 3;
      if (x === 0) ctx.lineTo(cardX + x, y);
      else ctx.lineTo(cardX + x, y);
    }
    ctx.lineTo(cardX + cardW, cardY + cardH);
    ctx.closePath();
    ctx.fillStyle = p.primary + '33';
    ctx.fill();
    ctx.restore();

    // Draw Front Liquid Wave
    ctx.save();
    ctx.beginPath();
    ctx.moveTo(cardX, cardY + cardH);
    for (let x = 0; x <= cardW; x += 4) {
      const normX = x / cardW;
      const wave = Math.sin(normX * Math.PI * 2.4 + this.wavePhase1) * waveAmp;
      const tilt = (normX - 0.5) * tiltOffset;
      const y = liquidBaseY + wave + tilt;
      if (x === 0) ctx.lineTo(cardX + x, y);
      else ctx.lineTo(cardX + x, y);
    }
    ctx.lineTo(cardX + cardW, cardY + cardH);
    ctx.closePath();
    ctx.fillStyle = liquidGrad;
    ctx.fill();

    // Meniscus Highlight Line on liquid surface
    ctx.save();
    ctx.beginPath();
    for (let x = 0; x <= cardW; x += 4) {
      const normX = x / cardW;
      const wave = Math.sin(normX * Math.PI * 2.4 + this.wavePhase1) * waveAmp;
      const tilt = (normX - 0.5) * tiltOffset;
      const y = liquidBaseY + wave + tilt;
      if (x === 0) ctx.moveTo(cardX + x, y);
      else ctx.lineTo(cardX + x, y);
    }
    ctx.strokeStyle = '#FFFFFF99';
    ctx.lineWidth = 2.2;
    ctx.stroke();
    ctx.restore();

    // Bubble Particles rising inside liquid
    ctx.save();
    this.bubbles.forEach(b => {
      b.y -= b.speed * (1 + this.sloshEnergy * 2);
      b.x += b.drift;
      if (b.y < 0) b.y = 1;
      if (b.x < 0) b.x = 1;
      if (b.x > 1) b.x = 0;

      const bx = cardX + b.x * cardW;
      const by = liquidBaseY + b.y * (cardY + cardH - liquidBaseY);

      if (by > liquidBaseY + 6) {
        ctx.beginPath();
        ctx.arc(bx, by, b.radius, 0, Math.PI * 2);
        ctx.fillStyle = `rgba(255, 255, 255, ${b.opacity * 0.7})`;
        ctx.fill();
      }
    });
    ctx.restore();

    // Target Threshold Line (75% or 65%)
    const targetRatio = this.inputs.TargetPct / 100.0;
    const targetY = cardY + cardH - (cardH * targetRatio);

    ctx.save();
    ctx.setLineDash([5, 5]);
    ctx.strokeStyle = p.targetColor;
    ctx.lineWidth = 1.2;
    ctx.beginPath();
    ctx.moveTo(cardX + 16, targetY);
    ctx.lineTo(cardX + cardW - 16, targetY);
    ctx.stroke();

    // Target Label Badge
    ctx.setLineDash([]);
    ctx.fillStyle = p.targetColor;
    ctx.font = '600 10px Outfit, sans-serif';
    ctx.textAlign = 'right';
    ctx.textBaseline = 'bottom';
    ctx.fillText(`Target ${this.inputs.TargetPct}%`, cardX + cardW - 20, targetY - 4);
    ctx.restore();

    // Portal Syncing Spinner Vortex overlay
    if (this.inputs.IsSyncing) {
      ctx.save();
      const centerX = cardX + cardW / 2;
      const centerY = cardY + cardH * 0.45;
      ctx.translate(centerX, centerY);
      ctx.rotate(this.syncSpinPhase);
      ctx.beginPath();
      ctx.arc(0, 0, 36, 0, Math.PI * 1.5);
      ctx.strokeStyle = '#FFFFFF';
      ctx.lineWidth = 3;
      ctx.lineCap = 'round';
      ctx.stroke();
      ctx.restore();
    }

    // Top Header Row in Vessel
    ctx.save();
    // Live / Cached Pill
    const pillX = cardX + 22;
    const pillY = cardY + 22;
    ctx.fillStyle = p.badgeBg;
    ctx.beginPath();
    ctx.roundRect(pillX, pillY, 110, 26, 13);
    ctx.fill();

    // Dot indicator
    ctx.beginPath();
    ctx.arc(pillX + 14, pillY + 13, 4, 0, Math.PI * 2);
    ctx.fillStyle = p.primary;
    ctx.fill();

    ctx.fillStyle = p.textPrimary;
    ctx.font = '600 11px Outfit, sans-serif';
    ctx.textAlign = 'left';
    ctx.textBaseline = 'middle';
    ctx.fillText(
      this.inputs.IsSyncing ? 'Syncing...' : (this.inputs.PortalDown ? 'Offline' : 'Live Sync'),
      pillX + 26,
      pillY + 13
    );

    // Expressive Status Mascot Face
    this.renderMascotFace(ctx, cardX + cardW - 38, cardY + 34, 18, p);
    ctx.restore();

    // Central Percentage & Typography
    ctx.save();
    const textCenterY = cardY + cardH * 0.52;
    ctx.fillStyle = p.textPrimary;
    ctx.font = '800 54px Outfit, sans-serif';
    ctx.textAlign = 'center';
    ctx.textBaseline = 'middle';
    ctx.fillText(`${this.displayPct.toFixed(1)}%`, cardX + cardW / 2, textCenterY);

    // Contextual Actionable Advice (Utopia's signature safe bunk calculation)
    let bufferAdvice = '';
    if (this.displayPct >= this.inputs.TargetPct) {
      const safeBunks = Math.max(0, Math.floor((this.displayPct - this.inputs.TargetPct) / 1.8));
      bufferAdvice = safeBunks > 0 ? `✨ Can safely miss ${safeBunks} class${safeBunks > 1 ? 'es' : ''}` : `🎯 Exactly on ${this.inputs.TargetPct}% line`;
    } else {
      const needed = Math.max(1, Math.ceil((this.inputs.TargetPct - this.displayPct) * 1.6));
      bufferAdvice = `⚠️ Attend ${needed} consecutive class${needed > 1 ? 'es' : ''} to recover`;
    }

    ctx.font = '500 13px Outfit, sans-serif';
    ctx.fillStyle = p.textSecondary;
    ctx.fillText(bufferAdvice, cardX + cardW / 2, textCenterY + 42);
    ctx.restore();

    // Ripples from tap
    ctx.save();
    this.ripples.forEach(r => {
      ctx.beginPath();
      ctx.arc(r.x, r.y, r.radius, 0, Math.PI * 2);
      ctx.strokeStyle = `rgba(255, 255, 255, ${r.opacity})`;
      ctx.lineWidth = 2;
      ctx.stroke();
    });
    ctx.restore();

    // Glass Vessel Border
    ctx.restore(); // unclip
    ctx.save();
    ctx.beginPath();
    ctx.roundRect(cardX, cardY, cardW, cardH, radius);
    ctx.strokeStyle = p.cardBorder;
    ctx.lineWidth = 1.2;
    ctx.stroke();
    ctx.restore();
  }

  // Expressive mood glyph (changes with attendance threshold)
  renderMascotFace(ctx, x, y, size, p) {
    ctx.save();
    ctx.translate(x, y);

    // Mascot Head Bubble
    ctx.beginPath();
    ctx.arc(0, 0, size, 0, Math.PI * 2);
    ctx.fillStyle = p.badgeBg;
    ctx.fill();
    ctx.strokeStyle = p.primary;
    ctx.lineWidth = 1.5;
    ctx.stroke();

    const mood = p.mood;
    ctx.fillStyle = p.primary;
    ctx.strokeStyle = p.primary;
    ctx.lineWidth = 1.8;
    ctx.lineCap = 'round';

    if (mood === 'safe') {
      // Zen Happy Eyes (Arcs) & Smile
      ctx.beginPath();
      ctx.arc(-5, -2, 3, Math.PI, 0);
      ctx.arc(5, -2, 3, Math.PI, 0);
      ctx.stroke();

      ctx.beginPath();
      ctx.arc(0, 2, 5, 0.1, Math.PI - 0.1);
      ctx.stroke();
    } else if (mood === 'warning') {
      // Cautious Wide Eyes & Straight Mouth
      ctx.beginPath();
      ctx.arc(-5, -2, 2.2, 0, Math.PI * 2);
      ctx.arc(5, -2, 2.2, 0, Math.PI * 2);
      ctx.fill();

      ctx.beginPath();
      ctx.moveTo(-4, 5);
      ctx.lineTo(4, 5);
      ctx.stroke();
    } else {
      // Anxious Downward Mouth & Sweat Droplet
      ctx.beginPath();
      ctx.arc(-5, -2, 2, 0, Math.PI * 2);
      ctx.arc(5, -2, 2, 0, Math.PI * 2);
      ctx.fill();

      ctx.beginPath();
      ctx.arc(0, 8, 4, Math.PI + 0.2, -0.2);
      ctx.stroke();

      // Sweat Drop
      ctx.beginPath();
      ctx.arc(9, -7, 2, 0, Math.PI * 2);
      ctx.fillStyle = '#60A5FA';
      ctx.fill();
    }
    ctx.restore();
  }

  // ─────────────────────────────────────────────────────────────
  // ARTBOARD 2: WHAT-IF SIMULATOR DIAL
  // ─────────────────────────────────────────────────────────────
  renderWhatIfArtboard(ctx, w, h, p) {
    const cardW = Math.min(w * 0.92, 380);
    const cardH = Math.min(h * 0.88, 260);
    const cardX = (w - cardW) / 2;
    const cardY = (h - cardH) / 2;
    const radius = 24;

    ctx.save();
    ctx.beginPath();
    ctx.roundRect(cardX, cardY, cardW, cardH, radius);
    ctx.fillStyle = p.cardBg;
    ctx.fill();
    ctx.strokeStyle = p.cardBorder;
    ctx.lineWidth = 1.2;
    ctx.stroke();
    ctx.clip();

    // Projected calculation:
    // Base: 40 held, 32 attended (80%)
    const baseHeld = 45;
    const baseAttended = Math.round((this.inputs.AttendancePct / 100) * baseHeld);
    const newAttended = baseAttended + this.inputs.AttendCount;
    const newHeld = baseHeld + this.inputs.BunkCount + this.inputs.AttendCount;
    const projectedPct = Math.max(0, Math.min(100, (newAttended / Math.max(1, newHeld)) * 100));

    // Dial Center
    const dialX = cardX + cardW / 2;
    const dialY = cardY + 115;
    const dialRadius = 68;

    // Background Arc
    ctx.beginPath();
    ctx.arc(dialX, dialY, dialRadius, Math.PI * 0.8, Math.PI * 2.2);
    ctx.strokeStyle = p.isDark ? '#334155' : '#E2E8F0';
    ctx.lineWidth = 10;
    ctx.lineCap = 'round';
    ctx.stroke();

    // Active Projection Arc
    const startAngle = Math.PI * 0.8;
    const totalSweep = Math.PI * 1.4;
    const sweepAngle = startAngle + (totalSweep * (projectedPct / 100.0));

    ctx.beginPath();
    ctx.arc(dialX, dialY, dialRadius, startAngle, sweepAngle);
    ctx.strokeStyle = p.primary;
    ctx.lineWidth = 10;
    ctx.lineCap = 'round';
    ctx.stroke();

    // Target Notch on Arc
    const targetAngle = startAngle + (totalSweep * (this.inputs.TargetPct / 100.0));
    const notchX = dialX + Math.cos(targetAngle) * dialRadius;
    const notchY = dialY + Math.sin(targetAngle) * dialRadius;

    ctx.beginPath();
    ctx.arc(notchX, notchY, 5, 0, Math.PI * 2);
    ctx.fillStyle = '#FFFFFF';
    ctx.fill();
    ctx.strokeStyle = p.primary;
    ctx.lineWidth = 2;
    ctx.stroke();

    // Center Projected Percentage
    ctx.fillStyle = p.textPrimary;
    ctx.font = '800 28px Outfit, sans-serif';
    ctx.textAlign = 'center';
    ctx.textBaseline = 'middle';
    ctx.fillText(`${projectedPct.toFixed(1)}%`, dialX, dialY - 6);

    const delta = projectedPct - this.inputs.AttendancePct;
    ctx.font = '600 12px Outfit, sans-serif';
    ctx.fillStyle = delta >= 0 ? '#10B981' : '#EF4444';
    ctx.fillText(`${delta >= 0 ? '+' : ''}${delta.toFixed(1)}% delta`, dialX, dialY + 18);

    // Interactive Counters Bottom Strip
    const colW = (cardW - 48) / 2;
    const colY = cardY + cardH - 62;

    // Bunk Pill
    ctx.fillStyle = p.isDark ? 'rgba(239, 68, 68, 0.12)' : 'rgba(239, 68, 68, 0.08)';
    ctx.beginPath();
    ctx.roundRect(cardX + 20, colY, colW, 44, 12);
    ctx.fill();
    ctx.fillStyle = '#EF4444';
    ctx.font = '700 13px Outfit, sans-serif';
    ctx.textAlign = 'center';
    ctx.fillText(`-${this.inputs.BunkCount} Bunk${this.inputs.BunkCount === 1 ? '' : 's'}`, cardX + 20 + colW / 2, colY + 22);

    // Attend Pill
    ctx.fillStyle = p.isDark ? 'rgba(16, 185, 129, 0.12)' : 'rgba(16, 185, 129, 0.08)';
    ctx.beginPath();
    ctx.roundRect(cardX + cardW - 20 - colW, colY, colW, 44, 12);
    ctx.fill();
    ctx.fillStyle = '#10B981';
    ctx.font = '700 13px Outfit, sans-serif';
    ctx.textAlign = 'center';
    ctx.fillText(`+${this.inputs.AttendCount} Attends`, cardX + cardW - 20 - colW / 2, colY + 22);

    ctx.restore();
  }

  // ─────────────────────────────────────────────────────────────
  // ARTBOARD 3: INTERACTIVE SUBJECT BENTO TILE
  // ─────────────────────────────────────────────────────────────
  renderSubjectArtboard(ctx, w, h, p) {
    const cardW = Math.min(w * 0.92, 360);
    const cardH = 100;
    const cardX = (w - cardW) / 2;
    const cardY = (h - cardH) / 2;
    const radius = 20;

    ctx.save();
    ctx.beginPath();
    ctx.roundRect(cardX, cardY, cardW, cardH, radius);
    ctx.fillStyle = p.cardBg;
    ctx.fill();
    ctx.strokeStyle = p.cardBorder;
    ctx.lineWidth = 1.2;
    ctx.stroke();

    // Subject Icon Squircle
    const iconX = cardX + 16;
    const iconY = cardY + 16;
    ctx.fillStyle = p.badgeBg;
    ctx.beginPath();
    ctx.roundRect(iconX, iconY, 48, 48, 14);
    ctx.fill();

    // Mini Code / Lab Icon Glyph
    ctx.strokeStyle = p.primary;
    ctx.lineWidth = 2.2;
    ctx.lineCap = 'round';
    ctx.lineJoin = 'round';
    ctx.beginPath();
    ctx.moveTo(iconX + 18, iconY + 20);
    ctx.lineTo(iconX + 14, iconY + 24);
    ctx.lineTo(iconX + 18, iconY + 28);
    ctx.moveTo(iconX + 30, iconY + 20);
    ctx.lineTo(iconX + 34, iconY + 24);
    ctx.lineTo(iconX + 30, iconY + 28);
    ctx.stroke();

    // Subject Title & Stats
    ctx.fillStyle = p.textPrimary;
    ctx.font = '700 16px Outfit, sans-serif';
    ctx.textAlign = 'left';
    ctx.textBaseline = 'top';
    ctx.fillText('Operating Systems', cardX + 76, cardY + 18);

    ctx.fillStyle = p.textSecondary;
    ctx.font = '500 12px Outfit, sans-serif';
    ctx.fillText('28 / 34 classes attended', cardX + 76, cardY + 39);

    // Percentage Badge
    const badgeW = 62;
    const badgeH = 30;
    const badgeX = cardX + cardW - badgeW - 16;
    const badgeY = cardY + 18;
    ctx.fillStyle = p.badgeBg;
    ctx.beginPath();
    ctx.roundRect(badgeX, badgeY, badgeW, badgeH, 15);
    ctx.fill();

    ctx.fillStyle = p.primary;
    ctx.font = '800 13px Outfit, sans-serif';
    ctx.textAlign = 'center';
    ctx.textBaseline = 'middle';
    ctx.fillText('82.4%', badgeX + badgeW / 2, badgeY + badgeH / 2);

    // Tactile Linear Progress Bar
    const barX = cardX + 16;
    const barY = cardY + 76;
    const barW = cardW - 32;
    const barH = 6;

    ctx.fillStyle = p.isDark ? '#334155' : '#E2E8F0';
    ctx.beginPath();
    ctx.roundRect(barX, barY, barW, barH, 3);
    ctx.fill();

    ctx.fillStyle = p.primary;
    ctx.beginPath();
    ctx.roundRect(barX, barY, barW * 0.824, barH, 3);
    ctx.fill();

    ctx.restore();
  }

  // ─────────────────────────────────────────────────────────────
  // ARTBOARD 4: LIQUID DOCK NAVIGATION BAR
  // ─────────────────────────────────────────────────────────────
  renderDockArtboard(ctx, w, h, p) {
    const dockW = Math.min(w * 0.88, 320);
    const dockH = 60;
    const dockX = (w - dockW) / 2;
    const dockY = (h - dockH) / 2;
    const radius = 30;

    ctx.save();
    // Glassmorphic Dock Container
    ctx.beginPath();
    ctx.roundRect(dockX, dockY, dockW, dockH, radius);
    ctx.fillStyle = p.cardBg;
    ctx.fill();
    ctx.strokeStyle = p.cardBorder;
    ctx.lineWidth = 1;
    ctx.stroke();

    const tabs = ['Overview', 'What-If', 'Insights'];
    const tabW = dockW / 3;

    // Fluid Magnetic Active Blob
    const activeX = dockX + (this.inputs.ActiveTab * tabW);
    ctx.fillStyle = p.badgeBg;
    ctx.beginPath();
    ctx.roundRect(activeX + 8, dockY + 8, tabW - 16, dockH - 16, 22);
    ctx.fill();

    // Bottom Pill Accent
    ctx.fillStyle = p.primary;
    ctx.beginPath();
    ctx.roundRect(activeX + tabW / 2 - 8, dockY + dockH - 10, 16, 3, 2);
    ctx.fill();

    // Render Tab Items
    tabs.forEach((tab, i) => {
      const isSelected = this.inputs.ActiveTab === i;
      ctx.fillStyle = isSelected ? p.primary : p.textSecondary;
      ctx.font = isSelected ? '700 13px Outfit, sans-serif' : '500 13px Outfit, sans-serif';
      ctx.textAlign = 'center';
      ctx.textBaseline = 'middle';
      ctx.fillText(tab, dockX + (i * tabW) + tabW / 2, dockY + dockH / 2 - 2);
    });

    ctx.restore();
  }

  // ─────────────────────────────────────────────────────────────
  // ARTBOARD 5: FULL SCREEN MOBILE MOCKUP
  // ─────────────────────────────────────────────────────────────
  renderFullScreenArtboard(ctx, w, h, p) {
    const phoneW = Math.min(w * 0.95, 360);
    const phoneH = Math.min(h * 0.95, 620);
    const phoneX = (w - phoneW) / 2;
    const phoneY = (h - phoneH) / 2;
    const phoneR = 36;

    ctx.save();
    // Phone Device Frame
    ctx.beginPath();
    ctx.roundRect(phoneX, phoneY, phoneW, phoneH, phoneR);
    ctx.fillStyle = p.bg;
    ctx.fill();
    ctx.strokeStyle = p.cardBorder;
    ctx.lineWidth = 2;
    ctx.stroke();
    ctx.clip();

    // Mobile App Top Bar
    ctx.fillStyle = p.textPrimary;
    ctx.font = '700 18px Outfit, sans-serif';
    ctx.textAlign = 'left';
    ctx.fillText('Attendance', phoneX + 24, phoneY + 44);

    ctx.fillStyle = p.primary;
    ctx.font = '600 11px Outfit, sans-serif';
    ctx.fillText(
      this.inputs.IsSyncing ? 'Syncing portal...' : 'Aditya University • Sem 6',
      phoneX + 24,
      phoneY + 62
    );

    // Render Miniature Hero Vessel Inside Phone
    ctx.save();
    const heroW = phoneW - 40;
    const heroH = 190;
    const heroX = phoneX + 20;
    const heroY = phoneY + 84;

    ctx.beginPath();
    ctx.roundRect(heroX, heroY, heroW, heroH, 22);
    ctx.fillStyle = p.cardBg;
    ctx.fill();
    ctx.strokeStyle = p.cardBorder;
    ctx.stroke();
    ctx.clip();

    // Mini liquid fill
    const fillRatio = Math.max(0.04, Math.min(0.96, this.displayPct / 100.0));
    const liquidBaseY = heroY + heroH - (heroH * fillRatio);
    ctx.fillStyle = p.primary + '55';
    ctx.fillRect(heroX, liquidBaseY, heroW, heroY + heroH - liquidBaseY);

    ctx.fillStyle = p.primary;
    ctx.fillRect(heroX, liquidBaseY, heroW, 3);

    // Mini percentage
    ctx.fillStyle = p.textPrimary;
    ctx.font = '800 38px Outfit, sans-serif';
    ctx.textAlign = 'center';
    ctx.fillText(`${this.displayPct.toFixed(1)}%`, heroX + heroW / 2, heroY + 85);

    ctx.font = '500 11px Outfit, sans-serif';
    ctx.fillStyle = p.textSecondary;
    ctx.fillText(`Target: ${this.inputs.TargetPct}% • Overall Status`, heroX + heroW / 2, heroY + 115);
    ctx.restore();

    // Subject List Section Header
    ctx.fillStyle = p.textPrimary;
    ctx.font = '700 15px Outfit, sans-serif';
    ctx.textAlign = 'left';
    ctx.fillText('Enrolled Subjects (5)', phoneX + 24, phoneY + 304);

    // Sample Subject Cards in list
    const subjects = [
      { name: 'Computer Networks', attended: 34, held: 38, pct: '89.5%' },
      { name: 'Machine Learning', attended: 26, held: 35, pct: '74.2%' },
      { name: 'Cloud Computing', attended: 19, held: 30, pct: '63.3%' }
    ];

    subjects.forEach((sub, i) => {
      const subY = phoneY + 322 + (i * 72);
      ctx.save();
      ctx.beginPath();
      ctx.roundRect(phoneX + 20, subY, phoneW - 40, 62, 16);
      ctx.fillStyle = p.cardBg;
      ctx.fill();
      ctx.strokeStyle = p.cardBorder;
      ctx.stroke();

      ctx.fillStyle = p.textPrimary;
      ctx.font = '600 13px Outfit, sans-serif';
      ctx.fillText(sub.name, phoneX + 36, subY + 26);

      ctx.fillStyle = p.textSecondary;
      ctx.font = '500 11px Outfit, sans-serif';
      ctx.fillText(`${sub.attended}/${sub.held} classes`, phoneX + 36, subY + 44);

      // Mini badge
      const numPct = parseFloat(sub.pct);
      const subColor = numPct >= 75 ? '#10B981' : (numPct >= 65 ? '#F59E0B' : '#EF4444');
      ctx.fillStyle = subColor;
      ctx.font = '700 12px Outfit, sans-serif';
      ctx.textAlign = 'right';
      ctx.fillText(sub.pct, phoneX + phoneW - 36, subY + 34);
      ctx.restore();
    });

    // Mobile Dock Nav Bar
    const dockW = phoneW - 60;
    const dockH = 50;
    const dockX = phoneX + 30;
    const dockY = phoneY + phoneH - 68;

    ctx.save();
    ctx.beginPath();
    ctx.roundRect(dockX, dockY, dockW, dockH, 25);
    ctx.fillStyle = p.isDark ? 'rgba(15, 23, 42, 0.92)' : 'rgba(255, 255, 255, 0.92)';
    ctx.fill();
    ctx.strokeStyle = p.cardBorder;
    ctx.stroke();

    const items = ['Overview', 'What-If', 'Insights'];
    items.forEach((item, i) => {
      const isSel = i === this.inputs.ActiveTab;
      ctx.fillStyle = isSel ? p.primary : p.textSecondary;
      ctx.font = isSel ? '700 11px Outfit, sans-serif' : '500 11px Outfit, sans-serif';
      ctx.textAlign = 'center';
      ctx.fillText(item, dockX + (dockW / 3) * (i + 0.5), dockY + 28);
    });
    ctx.restore();

    ctx.restore(); // unclip phone
  }
}

window.RiveAttendanceEngine = RiveAttendanceEngine;
