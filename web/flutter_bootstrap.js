{{flutter_js}}
{{flutter_build_config}}

const startupShell = document.getElementById('startup-shell');
const startupMessage = document.getElementById('startup-message');
let startupReady = false;

function setStartupMessage(message) {
  if (startupMessage) startupMessage.textContent = message;
}

function showStartupError() {
  if (startupReady || !startupShell) return;
  startupShell.classList.add('is-error');
  setStartupMessage('تعذر تحميل الواجهة. تحقق من الاتصال ثم أعد المحاولة. · The app could not load. Check the connection and retry.');
}

const startupTimeout = window.setTimeout(showStartupError, 30000);

_flutter.loader.load({
  onEntrypointLoaded: async function(engineInitializer) {
    setStartupMessage('جاري تشغيل الواجهة… · Starting the app…');
    try {
      const appRunner = await engineInitializer.initializeEngine();
      await appRunner.runApp();
      requestAnimationFrame(() => requestAnimationFrame(() => {
        startupReady = true;
        window.clearTimeout(startupTimeout);
        if (startupShell) {
          startupShell.classList.add('is-hidden');
          window.setTimeout(() => startupShell.remove(), 220);
        }
      }));
    } catch (error) {
      console.error('Sabiha Hub startup failed', error);
      showStartupError();
    }
  },
});

window.addEventListener('error', (event) => {
  if (!startupReady && event.target instanceof HTMLScriptElement) showStartupError();
}, true);
window.addEventListener('unhandledrejection', () => {
  if (!startupReady) showStartupError();
});
