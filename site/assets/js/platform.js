/* Recommend a platform locally. Never initiate a download or redirect.
   A link from the Windows site can explicitly request the Mac page. */
(() => {
  const hint = new URLSearchParams(location.search).get('platform');
  const ua = navigator.userAgent || '';
  const client = navigator.userAgentData;
  const platform = client?.platform || navigator.platform || '';
  const mobile = client?.mobile || /Android|iPhone|iPad|iPod|Windows Phone/i.test(ua);
  const windows = !mobile && (/^(?:Windows|Win32|Win64|WinCE)$/i.test(platform) ||
    (!client?.platform && /Windows NT/i.test(ua)));
  if (hint !== 'mac' && windows) document.documentElement.classList.add('windows-pc');
})();
