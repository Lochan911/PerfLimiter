const menu = document.querySelector('.menu');
menu.addEventListener('click', (e) => { if (e.target.closest('a')) menu.open = false; });
menu.addEventListener('keydown', (e) => {
  if (e.key === 'Escape') { menu.open = false; menu.querySelector('summary').focus(); }
});
document.addEventListener('click', (e) => { if (!menu.contains(e.target)) menu.open = false; });

const platform = navigator.userAgentData?.platform || navigator.platform || navigator.userAgent || '';
const mobile = navigator.userAgentData?.mobile || /iPad|iPhone|Windows Phone|Android/i.test(navigator.userAgent);
if (!mobile && /Windows|Win32|Win64/i.test(platform)) {
  document.getElementById('pc-version').textContent = 'Windows detected · x64 · 0.2.0-preview.1';
} else if (!mobile && /Mac/i.test(platform) && navigator.maxTouchPoints < 2) {
  document.querySelector('.other').hidden = false;
}

for (const copy of document.querySelectorAll('.copy-hash')) {
  if (!navigator.clipboard?.writeText) break;
  copy.hidden = false;
  copy.addEventListener('click', async () => {
    const hash = copy.parentElement.querySelector('code');
    try {
      await navigator.clipboard.writeText(hash.textContent);
      copy.textContent = 'Copied';
    } catch {
      const range = document.createRange();
      range.selectNodeContents(hash);
      const selection = getSelection();
      selection.removeAllRanges(); selection.addRange(range);
      copy.textContent = 'Selected';
    }
    setTimeout(() => { copy.textContent = 'Copy hash'; }, 2300);
  });
}
