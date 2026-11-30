(() => {
  // This object exists only in the extension's isolated world, never on page window.wrappedJSObject.
  if (globalThis.__vaultsyncFillV1) return;
  let state = null;
  const tokens = element => (element.getAttribute('autocomplete') ?? '').toLowerCase().split(/\s+/).filter(Boolean);
  const excluded = element => tokens(element).some(t => t === 'new-password' ||
    t === 'one-time-code' || t.startsWith('cc-'));
  function visible(element) {
    if (!element.isConnected || element.disabled || element.readOnly ||
        element.getBoundingClientRect().width <= 0 || element.getBoundingClientRect().height <= 0) return false;
    for (let node = element; node instanceof Element; node = node.parentElement) {
      const style = getComputedStyle(node);
      if (style.display === 'none' || style.visibility !== 'visible' || Number(style.opacity) === 0) return false;
    }
    return true;
  }
  function action(element) {
    const form = element.form;
    if (!form) return location.href;
    return new URL(form.getAttribute('action') || location.href, document.baseURI).href;
  }
  function sameOriginAction(element) {
    try { const url = new URL(action(element)); return url.origin === location.origin && !url.username && !url.password; }
    catch (_) { return false; }
  }
  function snapshot(element) {
    return { element, form: element.form, type: element.type,
      autocomplete: element.getAttribute('autocomplete'), action: action(element) };
  }
  function unchanged(saved) {
    const element = saved.element;
    return element.ownerDocument === document && visible(element) && !excluded(element) &&
      element.form === saved.form && element.type === saved.type &&
      element.getAttribute('autocomplete') === saved.autocomplete && action(element) === saved.action && sameOriginAction(element);
  }
  function allowedUser(element) {
    if (!['text', 'email'].includes(element.type) || excluded(element)) return false;
    const identifier = [element.name, element.id, element.getAttribute('data-a-target'),
      element.getAttribute('aria-label'), element.getAttribute('placeholder')]
      .filter(Boolean).join('-').normalize('NFKD').replace(/[\u0300-\u036f]/g, '');
    return tokens(element).some(t => t === 'username' || t === 'email') || element.type === 'email' ||
      /(^|[-_.\s])(user(name)?|email([\s_-]?address)?|login)([-_.\s]|$)/i.test(identifier);
  }
  function prepare() {
    state = null;
    try {
      if (window.top !== window || location.protocol !== 'https:' || document.visibilityState !== 'visible') {
        throw new Error('Somente o formulário principal de uma página HTTPS é aceito.');
      }
      const all = Array.from(document.querySelectorAll('input'));
      if (all.length > 1000) throw new Error('Formulário grande demais.');
      const inputs = all.filter(visible);
      const active = document.activeElement;
      if (inputs.includes(active) && (excluded(active) || !['text', 'email', 'password'].includes(active.type))) {
        throw new Error('Este campo não é um login compatível.');
      }
      const passwords = inputs.filter(e => e.type === 'password' && !excluded(e));
      let group = passwords;
      if (inputs.includes(active) && active.form) group = passwords.filter(e => e.form === active.form);
      if (group.length > 1) throw new Error('Há mais de um campo de senha. Selecione um login simples.');
      const password = group[0] ?? null;
      let users = inputs.filter(e => allowedUser(e) && (!password || e.form === password.form));
      if (!password && inputs.includes(active)) users = users.filter(e => e === active);
      if (password && users.length === 0) {
        users = inputs.filter(e => e.type === 'text' && !excluded(e) && e.form === password.form &&
          tokens(e).length === 0 && (e.compareDocumentPosition(password) & Node.DOCUMENT_POSITION_FOLLOWING));
      }
      if (!password && users.length === 0) {
        throw new Error('Abra a tela de login, toque no campo de usuário e tente novamente.');
      }
      if (users.length > 1) throw new Error('Não foi possível identificar um único login.');
      const username = users[0] ?? null;
      if (![username, password].filter(Boolean).every(sameOriginAction)) throw new Error('O formulário aponta para outro site. Preenchimento bloqueado.');
      const nonce = crypto.randomUUID();
      state = { nonce, url: location.href, origin: location.origin, created: Date.now(),
        username: username && snapshot(username), password: password && snapshot(password) };
      return { ok: true, nonce, origin: state.origin, username: !!username, password: !!password };
    } catch (error) { return { ok: false, error: error.message }; }
  }
  function fill(nonce, origin, values) {
    const saved = state;
    state = null; // Consume before any DOM event can re-enter this function.
    const current = () => saved && saved.nonce === nonce && saved.origin === origin &&
      location.origin === origin && location.href === saved.url && window.top === window &&
      document.visibilityState === 'visible' && Date.now() - saved.created < 120000;
    if (!current() || typeof values !== 'object' || !values) return { ok: false };
    const fields = ['username', 'password'].filter(key => saved[key]);
    if (Object.keys(values).sort().join(',') !== [...fields].sort().join(',') ||
        !fields.every(key => typeof values[key] === 'string' && values[key].length > 0 &&
          values[key].length <= 16384 && unchanged(saved[key]) &&
          (saved[key].element.maxLength < 0 || values[key].length <= saved[key].element.maxLength))) return { ok: false };
    for (const key of fields) {
      if (!current() || !unchanged(saved[key])) return { ok: false };
      const element = saved[key].element;
      const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set;
      setter.call(element, values[key]);
      element.dispatchEvent(new Event('input', { bubbles: true }));
      element.dispatchEvent(new Event('change', { bubbles: true }));
    }
    return { ok: true };
  }
  // Lê o que já está no formulário, para o usuário mandar guardar no VaultSync.
  // Mesmas guardas do preenchimento: a página não pode ter mudado, e o estado é
  // consumido de uma vez.
  function capture(nonce, origin) {
    const saved = state;
    state = null;
    const current = saved && saved.nonce === nonce && saved.origin === origin &&
      location.origin === origin && location.href === saved.url && window.top === window &&
      document.visibilityState === 'visible' && Date.now() - saved.created < 120000;
    if (!current) return { ok: false, error: 'A página mudou. Solicite novamente.' };
    if (!saved.username || !saved.password) {
      return { ok: false, error: 'Preencha usuário e senha antes de salvar.' };
    }
    if (!unchanged(saved.username) || !unchanged(saved.password)) {
      return { ok: false, error: 'O formulário mudou. Solicite novamente.' };
    }
    const username = saved.username.element.value;
    const password = saved.password.element.value;
    const valid = value => typeof value === 'string' && value.length > 0 && value.length <= 16384;
    if (!valid(username) || !valid(password)) {
      return { ok: false, error: 'Preencha usuário e senha antes de salvar.' };
    }
    return { ok: true, origin: saved.origin, username, password };
  }

  globalThis.__vaultsyncFillV1 = Object.freeze({ prepare, fill, capture });
})();
