const api = globalThis.browser ?? globalThis.chrome;
const fill = document.getElementById('fill');
const save = document.getElementById('save');
const auto = document.getElementById('auto');
// Um interruptor só, valendo para todo site HTTPS.
const ALL_SITES = 'https://*/*';
const cancel = document.getElementById('cancel');
const status = document.getElementById('status');
let tabId;
async function refresh() {
  try {
    const [tab] = await api.tabs.query({ active: true, currentWindow: true });
    tabId = tab?.id;
    const url = new URL(tab?.url ?? '');
    document.getElementById('origin').textContent = url.origin;
    auto.checked = await api.permissions.contains({ origins: [ALL_SITES] });
    const state = await api.runtime.sendMessage({ type: 'status', tabId });
    const blocked = url.protocol !== 'https:' || !!state?.busy;
    fill.disabled = blocked;
    save.disabled = blocked;
    cancel.hidden = !state?.busy;
    status.textContent = state?.message ?? (url.protocol !== 'https:' ? 'Abra uma página HTTPS.' : 'Pronto para preencher.');
  } catch (_) {
    fill.disabled = true;
    save.disabled = true;
    status.textContent = 'Abra uma página HTTPS normal. Páginas internas do navegador não são aceitas.';
  }
}
fill.addEventListener('click', async () => {
  fill.disabled = true;
  status.textContent = 'Aguarde a janela do VaultSync…';
  try {
    const result = await api.runtime.sendMessage({ type: 'fill', tabId });
    status.textContent = result?.message ?? 'Confira a janela do VaultSync.';
    cancel.hidden = !result?.busy;
    fill.disabled = !!result?.busy;
  } catch (_) { status.textContent = 'Não foi possível iniciar. Reabra a extensão e tente novamente.'; }
});
auto.addEventListener('change', async () => {
  const wanted = auto.checked;
  try {
    // O pedido precisa sair do gesto do usuário: o Firefox recusa fora dele.
    const ok = wanted
      ? await api.permissions.request({ origins: [ALL_SITES] })
      : await api.permissions.remove({ origins: [ALL_SITES] });
    auto.checked = wanted ? ok : !ok;
    status.textContent = auto.checked
      ? 'Logins enviados em qualquer site HTTPS serão oferecidos para salvar.'
      : 'Salvamento automático desligado.';
  } catch (_) {
    auto.checked = !wanted;
    status.textContent = 'Não foi possível alterar a permissão.';
  }
});
save.addEventListener('click', async () => {
  fill.disabled = true;
  save.disabled = true;
  status.textContent = 'Lendo o formulário…';
  try {
    const result = await api.runtime.sendMessage({ type: 'save', tabId });
    status.textContent = result?.message ?? 'Confira a janela do VaultSync.';
    cancel.hidden = !result?.busy;
    fill.disabled = !!result?.busy;
    save.disabled = !!result?.busy;
  } catch (_) { status.textContent = 'Não foi possível iniciar. Reabra a extensão e tente novamente.'; }
});
cancel.addEventListener('click', async () => {
  await api.runtime.sendMessage({ type: 'cancel', tabId });
  await refresh();
});
refresh();
