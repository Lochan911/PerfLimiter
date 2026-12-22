/* Buy me a beer. The only source of addresses is donate/wallets.json; nothing here takes money,
   connects a wallet or claims that a payment arrived. */
import { $, $$, el, num, getJSON, copy } from './lib.js';

/* ---- optional card or PayPal style link, off unless the owner sets one allowed address ---- */
const HOSTS = [
  [/^https:\/\/github\.com\/sponsors\/[A-Za-z0-9-]{1,39}$/, 'GitHub Sponsors'],
  [/^https:\/\/ko-fi\.com\/[A-Za-z0-9_]{1,40}$/, 'Ko-fi'],
  [/^https:\/\/(?:www\.)?buymeacoffee\.com\/[A-Za-z0-9_.-]{1,40}$/, 'Buy Me a Coffee'],
  [/^https:\/\/www\.paypal\.com\/donate\/?\?hosted_button_id=[A-Z0-9]{5,20}$/, 'PayPal'],
  [/^https:\/\/(?:www\.)?paypal\.me\/[A-Za-z0-9]{1,40}$/, 'PayPal'],
];
export function readHosted(value) {
  const url = typeof value === 'string' ? value.trim() : '';
  const hit = HOSTS.find(([re]) => re.test(url));
  return hit ? { url, name: hit[1] } : null;
}

export function usableWallets(data) {
  const seen = new Set();
  return (data && Array.isArray(data.wallets) ? data.wallets : []).filter((w) => {
    const good = w && !w.disabled && /^[a-z0-9-]{2,40}$/.test(w.id) && !seen.has(w.id)
      && typeof w.asset === 'string' && /^[A-Z0-9]{2,8}$/.test(w.asset) && typeof w.network === 'string' && w.network.length > 1 && w.network.length < 60
      && typeof w.address === 'string' && /^[A-Za-z0-9]{20,128}$/.test(w.address)
      && typeof w.qr === 'string' && /^qr\/[a-z0-9-]+\.(jpe?g|png)$/.test(w.qr) && typeof w.sha256 === 'string' && /^[0-9a-f]{64}$/.test(w.sha256);
    if (good) seen.add(w.id);
    return good;
  });
}

const qrs = new Map();
function loadQR(w) {
  if (!qrs.has(w.id)) qrs.set(w.id, (async () => {
    if (w.qr_payload_verified !== true) return { why: 'This QR code hasn’t been checked, so it isn’t shown. Use the address.' };
    if (!globalThis.crypto?.subtle) return { why: 'This browser can’t check the QR code, so it isn’t shown. Use the address.' };
    const res = await fetch(`./donate/${w.qr}`, { credentials: 'omit' });
    if (!res.ok) throw new Error(`HTTP ${res.status}`);
    const bytes = await res.arrayBuffer();
    const hash = [...new Uint8Array(await crypto.subtle.digest('SHA-256', bytes))].map((b) => b.toString(16).padStart(2, '0')).join('');
    if (hash !== w.sha256) return { why: 'The QR code doesn’t match its published fingerprint, so it isn’t shown. Use the address.' };
    return { url: URL.createObjectURL(new Blob([bytes], { type: w.qr.endsWith('png') ? 'image/png' : 'image/jpeg' })) };
  })().catch(() => { qrs.delete(w.id); return { why: 'The QR code couldn’t load. Use the address.' }; }));
  return qrs.get(w.id);
}

const COINS = { BTC: ['bitcoin', 8], ETH: ['ethereum', 6], SOL: ['solana', 4], BNB: ['binancecoin', 5], USDT: ['tether', 2], USDC: ['usd-coin', 2] };
let prices = null;
const getPrices = () => (prices ??= getJSON(`https://api.coingecko.com/api/v3/simple/price?vs_currencies=usd&include_last_updated_at=true&ids=${Object.values(COINS).map((c) => c[0]).join(',')}`, { minutes: 10 })
  .catch(() => { prices = null; return null; }));

export function readAmount(choice, custom) {
  const v = choice === 'custom' ? (/^\d{1,5}(\.\d{1,2})?$/.test(String(custom).trim()) ? Number(custom) : NaN) : Number(choice);
  return Number.isFinite(v) && v >= 1 && v <= 10000 ? v : null;
}
const dollars = (v) => `$${num(v, Number.isInteger(v) ? 0 : 2)}`;

export function initSupport() {
  const box = $('#donate'), button = $('#crypto-btn'), status = $('#crypto-status'), custom = $('#custom-amount');
  const amount = () => readAmount($('[name="amount"]:checked').value, custom.value);
  let wallets = null, current = null, turn = 0;

  /* ---- hosted link ---- */
  const hosted = readHosted($('meta[name="perflimiter:support-url"]')?.content);
  if (hosted) {
    $('#hosted-link').href = hosted.url;
    $('#hosted-link').textContent = `Tip with ${hosted.name}`;
    $('#hosted').hidden = false;
    button.className = 'btn btn-quiet';
  }

  function label() {
    const usd = amount();
    button.textContent = usd ? `Send ${dollars(usd)} in crypto` : 'Send crypto';
    if (hosted) $('#hosted-note').textContent = `${hosted.name} opens its own page and handles the payment. ${usd ? `Choose ${dollars(usd)} there.` : 'Choose the amount there.'}`;
    $('#custom-row').hidden = $('[name="amount"]:checked').value !== 'custom';
    custom.setAttribute('aria-invalid', String(!usd && custom.value !== ''));
    if (current) estimate();
  }

  function choose(w) {
    current = w;
    const mine = ++turn;
    // Clear everything from the previous choice first.
    $('#qr').replaceChildren(el('p', { text: 'Checking the QR code…' }));
    $('#copy-status').textContent = '';
    $('#copy').textContent = 'Copy address';
    $('#estimate').textContent = '';
    $('#address').textContent = w.address;
    $('[data-coin]').textContent = w.asset;
    $('[data-net]').textContent = w.network;
    $('#copy').setAttribute('aria-label', `Copy ${w.asset} address on ${w.network}`);
    $$('[name="asset"]').forEach((i) => { i.checked = i.value === w.asset; });
    const nets = wallets.filter((x) => x.asset === w.asset);
    $('#network').replaceChildren(...nets.map((x) => el('option', { value: x.id, text: x.network })));
    $('#network').value = w.id;
    loadQR(w).then((qr) => {
      if (mine !== turn) return;            // another network was chosen meanwhile
      $('#qr').replaceChildren(qr.url
        ? el('img', { src: qr.url, width: 220, height: 220, alt: `QR code for the ${w.asset} address on ${w.network}. It holds the same address as the text.` })
        : el('p', { text: qr.why }));
    });
    estimate();
  }

  let ask = 0;
  async function estimate() {
    const w = current, usd = amount(), out = $('#estimate'), mine = ++ask;
    if (!usd) { out.textContent = 'Enter an amount from $1 to $10,000 to see an estimate.'; return; }
    out.textContent = `Looking up the ${w.asset} price…`;
    const [id, digits] = COINS[w.asset] ?? [];
    const p = id ? (await getPrices())?.[id] : null;
    if (mine !== ask) return;
    if (!p || !(p.usd > 0)) { out.textContent = `No price right now. Send about ${dollars(usd)} in ${w.asset}. Your wallet shows the dollar value before you confirm.`; return; }
    const mins = Number.isFinite(p.last_updated_at) ? Math.max(0, Math.round((Date.now() / 1000 - p.last_updated_at) / 60)) : null;
    const age = mins == null ? 'age unknown' : mins < 1 ? 'less than a minute old' : `${num(mins)} min old`;
    out.replaceChildren(el('strong', { text: `${dollars(usd)} ≈ ${num(usd / p.usd, digits)} ${w.asset}` }),
      ` CoinGecko price, ${age}${mins > 60 ? ' and possibly out of date' : ''}. Your wallet adds the network fee.`);
  }

  let opening = null;
  const open = () => (opening ??= (async () => {
    status.textContent = 'Loading the wallet list…';
    try {
      const data = await getJSON('./donate/wallets.json');
      wallets = usableWallets(data);
      if (!wallets.length) throw new Error('none');
      const chips = [...new Set(wallets.map((w) => w.asset))].map((a) => {
        const input = el('input', { type: 'radio', name: 'asset', value: a });
        input.addEventListener('change', () => choose(wallets.find((w) => w.asset === a)));
        return el('label', {}, input, el('span', { text: a }));
      });
      $('#asset-chips').replaceChildren(...chips);
      box.hidden = false;
      button.setAttribute('aria-expanded', 'true');
      status.textContent = 'The payment goes from your own wallet straight to mine. Nothing is charged here.';
      choose(wallets.find((w) => w.id === data.default) ?? wallets[0]);
      return true;
    } catch {
      opening = null; box.hidden = true;
      status.replaceChildren('The wallet list couldn’t load. The same addresses are in the app under Settings → Support, and in ',
        el('a', { href: 'https://github.com/OpenIteration/PerfLimiter/blob/main/Resources/donate/wallets.json', text: 'wallets.json on GitHub' }), '.');
      return false;
    }
  })());

  $('#network').addEventListener('change', (e) => { const w = wallets.find((x) => x.id === e.target.value); if (w) choose(w); });
  $$('[name="amount"]').forEach((i) => i.addEventListener('change', () => { label(); if (i.value === 'custom') custom.focus(); }));
  custom.addEventListener('input', label);
  button.setAttribute('role', 'button');
  button.setAttribute('aria-expanded', 'false');
  button.setAttribute('aria-controls', 'donate');
  const press = async (e) => {
    e.preventDefault();
    if (await open()) { box.scrollIntoView({ block: 'nearest' }); $('[name="asset"]:checked')?.focus({ preventScroll: true }); }
  };
  button.addEventListener('click', press);
  button.addEventListener('keydown', (e) => { if (e.key === ' ') press(e); });

  $('#copy').addEventListener('click', async () => {
    const w = current, res = await copy(w.address);
    if (w !== current) return;
    if (res === 'failed') {
      const s = getSelection(), r = document.createRange();
      r.selectNodeContents($('#address')); s.removeAllRanges(); s.addRange(r);
    }
    $('#copy').textContent = res === 'failed' ? 'Copy address' : 'Copied';
    $('#copy-status').textContent = {
      checked: 'Copied, and the clipboard matches the address.',
      copied: 'Copied. Compare the first and last characters after you paste.',
      failed: 'Couldn’t copy. The address is selected, so you can copy it yourself.',
    }[res];
  });

  label();
  const linked = () => { if (location.hash === '#donate') open().then((ok) => ok && box.scrollIntoView()); };
  addEventListener('hashchange', linked);
  linked();
}
