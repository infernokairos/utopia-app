/**
 * Utopia Attendance Rive Showcase - UI Driver & State Controller
 */

document.addEventListener('DOMContentLoaded', () => {
  const canvas = document.getElementById('riveCanvas');
  const engine = new RiveAttendanceEngine(canvas, { initialArtboard: 'hero' });

  // DOM Elements - Sliders & Inputs
  const pctSlider = document.getElementById('pctSlider');
  const pctValue = document.getElementById('pctValue');
  const target75Btn = document.getElementById('target75');
  const target65Btn = document.getElementById('target65');
  const syncToggle = document.getElementById('syncToggle');
  const offlineToggle = document.getElementById('offlineToggle');
  const bunkSlider = document.getElementById('bunkSlider');
  const bunkValue = document.getElementById('bunkValue');
  const attendSlider = document.getElementById('attendSlider');
  const attendValue = document.getElementById('attendValue');
  const themeToggle = document.getElementById('themeToggle');

  // Inspector Elements
  const inspState = document.getElementById('inspState');
  const inspPct = document.getElementById('inspPct');
  const inspTarget = document.getElementById('inspTarget');
  const inspTilt = document.getElementById('inspTilt');
  const inspSync = document.getElementById('inspSync');
  const inspStatus = document.getElementById('inspStatus');

  // Percentage Slider
  pctSlider.addEventListener('input', (e) => {
    const val = parseFloat(e.target.value);
    pctValue.textContent = `${val.toFixed(1)}%`;
    engine.setInput('AttendancePct', val);
  });

  // Target Toggle (75% vs 65%)
  target75Btn.addEventListener('click', () => {
    target75Btn.classList.add('active');
    target65Btn.classList.remove('active');
    engine.setInput('TargetPct', 75.0);
  });

  target65Btn.addEventListener('click', () => {
    target65Btn.classList.add('active');
    target75Btn.classList.remove('active');
    engine.setInput('TargetPct', 65.0);
  });

  // Syncing Toggle
  syncToggle.addEventListener('change', (e) => {
    engine.setInput('IsSyncing', e.target.checked);
  });

  // Offline Portal Toggle
  offlineToggle.addEventListener('change', (e) => {
    engine.setInput('PortalDown', e.target.checked);
  });

  // What-If Sliders
  bunkSlider.addEventListener('input', (e) => {
    const val = parseInt(e.target.value, 10);
    bunkValue.textContent = val;
    engine.setInput('BunkCount', val);
  });

  attendSlider.addEventListener('input', (e) => {
    const val = parseInt(e.target.value, 10);
    attendValue.textContent = val;
    engine.setInput('AttendCount', val);
  });

  // Theme Toggle (Dark / Light)
  let isDark = true;
  themeToggle.addEventListener('click', () => {
    isDark = !isDark;
    document.body.setAttribute('data-theme', isDark ? 'dark' : 'light');
    themeToggle.innerHTML = isDark ? '🌙 Theme: Dark' : '☀️ Theme: Light';
    engine.setInput('ThemeDark', isDark);
  });

  // Artboard Tabs
  const artboardTabs = document.querySelectorAll('.artboard-tab');
  artboardTabs.forEach(tab => {
    tab.addEventListener('click', () => {
      artboardTabs.forEach(t => t.classList.remove('active'));
      tab.classList.add('active');
      const targetArtboard = tab.getAttribute('data-artboard');
      engine.setArtboard(targetArtboard);
    });
  });

  // Preset Buttons
  document.getElementById('presetSafe').addEventListener('click', () => {
    setPreset({ pct: 88.5, target: 75, sync: false, offline: false, bunks: 0, attends: 0 });
  });

  document.getElementById('presetWarning').addEventListener('click', () => {
    setPreset({ pct: 74.8, target: 75, sync: false, offline: false, bunks: 0, attends: 0 });
  });

  document.getElementById('presetDanger').addEventListener('click', () => {
    setPreset({ pct: 58.4, target: 75, sync: false, offline: false, bunks: 0, attends: 0 });
  });

  document.getElementById('presetSyncing').addEventListener('click', () => {
    setPreset({ pct: 78.4, target: 75, sync: true, offline: false, bunks: 0, attends: 0 });
  });

  function setPreset(config) {
    pctSlider.value = config.pct;
    pctValue.textContent = `${config.pct.toFixed(1)}%`;
    engine.setInput('AttendancePct', config.pct);

    if (config.target === 75) {
      target75Btn.click();
    } else {
      target65Btn.click();
    }

    syncToggle.checked = config.sync;
    engine.setInput('IsSyncing', config.sync);

    offlineToggle.checked = config.offline;
    engine.setInput('PortalDown', config.offline);

    bunkSlider.value = config.bunks;
    bunkValue.textContent = config.bunks;
    engine.setInput('BunkCount', config.bunks);

    attendSlider.value = config.attends;
    attendValue.textContent = config.attends;
    engine.setInput('AttendCount', config.attends);
  }

  // Periodic State Machine Inspector Update
  setInterval(() => {
    const palette = engine.getThemePalette();
    const pct = engine.displayPct;
    const target = engine.inputs.TargetPct;

    inspPct.textContent = `${pct.toFixed(1)}%`;
    inspTarget.textContent = `${target}%`;
    inspTilt.textContent = `${engine.currentTilt.toFixed(2)}`;
    inspSync.textContent = engine.inputs.IsSyncing ? 'true (vortex)' : 'false';

    let stateName = 'Safe_Flow';
    if (engine.inputs.PortalDown) {
      stateName = 'Portal_Offline_Alert';
    } else if (engine.inputs.IsSyncing) {
      stateName = 'Portal_Live_Syncing';
    } else if (pct < 65) {
      stateName = 'Critical_Recovery';
    } else if (pct < target) {
      stateName = 'Warning_Caution';
    } else {
      stateName = 'Zen_Optimal';
    }

    inspState.textContent = stateName;
    inspStatus.style.backgroundColor = palette.primary;
  }, 100);

  // Flutter Code Modal
  const modal = document.getElementById('flutterModal');
  const openModalBtn = document.getElementById('btnFlutterCode');
  const closeModalBtn = document.getElementById('closeModalBtn');
  const copyCodeBtn = document.getElementById('copyCodeBtn');

  openModalBtn.addEventListener('click', () => {
    modal.classList.add('open');
  });

  closeModalBtn.addEventListener('click', () => {
    modal.classList.remove('open');
  });

  modal.addEventListener('click', (e) => {
    if (e.target === modal) modal.classList.remove('open');
  });

  copyCodeBtn.addEventListener('click', () => {
    const code = document.getElementById('flutterCodeBlock').innerText;
    navigator.clipboard.writeText(code).then(() => {
      copyCodeBtn.textContent = '✅ Copied!';
      setTimeout(() => copyCodeBtn.textContent = 'Copy Flutter Widget', 2000);
    });
  });
});
