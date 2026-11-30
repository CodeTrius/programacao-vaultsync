// Registrado dinamicamente, e somente nas origens que o usuário autorizou pelo
// próprio Firefox. Sem essa concessão o arquivo nunca roda em página alguma.
//
// A detecção do formulário não é reimplementada aqui: usa a mesma de content.js,
// que roda antes neste par. Duas heurísticas divergentes acabariam capturando
// campos diferentes dos que o preenchimento reconhece.
(() => {
  const api = globalThis.browser ?? globalThis.chrome;
  if (window.top !== window || location.protocol !== 'https:') return;
  if (globalThis.__vaultsyncAutosaveV1) return;
  globalThis.__vaultsyncAutosaveV1 = true;

  let sent = 0;
  addEventListener('submit', event => {
    // Envio sintético disparado por script da página não conta: só o gesto real.
    if (!event.isTrusted) return;
    if (Date.now() - sent < 2000) return;
    const detector = globalThis.__vaultsyncFillV1;
    if (!detector) return;
    try {
      const prepared = detector.prepare();
      // Salvar exige os dois campos: uma credencial sem usuário é inútil no cofre.
      if (!prepared.ok || !prepared.username || !prepared.password) return;
      const values = detector.capture(prepared.nonce, prepared.origin);
      if (!values.ok) return;
      sent = Date.now();
      api.runtime.sendMessage({ type: 'autosave', origin: values.origin,
        username: values.username, password: values.password });
      delete values.username;
      delete values.password;
    } catch (_) { /* Nunca atrapalhar o envio do formulário do usuário. */ }
  }, true);
})();
