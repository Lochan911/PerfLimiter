(() => {
  'use strict';
  const $ = (selector) => document.querySelector(selector);

  // Preserve bookmarks to the original single-page guide.
  function guideAnchor() {
    const id = location.hash.slice(1);
    if (/^[\w-]+$/.test(id) && !document.getElementById(id)) {
      location.replace('./guide.html#' + id);
    }
  }
  guideAnchor();
  window.addEventListener('hashchange', guideAnchor);

  const menu = $('.menu');
  const nav = $('#nav');
  function setMenu(open) {
    nav.classList.toggle('open', open);
    menu.setAttribute('aria-expanded', String(open));
    menu.setAttribute('aria-label', open ? 'Close menu' : 'Open menu');
  }
  menu.hidden = false;
  menu.addEventListener('click', () => setMenu(!nav.classList.contains('open')));
  document.addEventListener('click', event => {
    if (!menu.contains(event.target)) setMenu(false);
  });
  document.addEventListener('keydown', event => {
    if (event.key === 'Escape' && nav.classList.contains('open')) {
      setMenu(false);
      menu.focus();
    }
  });

  const film = $('#film');
  const video = $('video');
  $('#watch').addEventListener('click', event => {
    if (!film.showModal) return;
    event.preventDefault();
    video.poster = video.dataset.cover;
    film.showModal();
    video.play().catch(() => { /* Leave native playback controls available. */ });
  });
  film.addEventListener('click', event => {
    if (event.target === film) film.close();
  });
  film.addEventListener('close', () => {
    video.pause();
    video.currentTime = 0;
  });

  async function json(url) {
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), 8000);
    try {
      const result = await fetch(url, {credentials:'omit', signal: controller.signal});
      if (!result.ok) throw new Error(String(result.status));
      return await result.json();
    } finally { clearTimeout(timer); }
  }

  // Limit direct download links to the release's own DMG on this project.
  const repo = 'OpenIteration/PerfLimiter';
  json('https://api.github.com/repos/' + repo + '/releases/latest').then(release => {
    if (!/^v\d+\.\d+\.\d+$/.test(release.tag_name) || release.draft || release.prerelease) return;
    const version = release.tag_name.slice(1);
    const name = 'PerfLimiter-' + version + '.dmg';
    const url = 'https://github.com/' + repo + '/releases/download/' + release.tag_name + '/' + name;
    const asset = release.assets.find(a => a.name === name && a.browser_download_url === url);
    if (!asset) return;
    $('[data-version]').textContent = version;
    $('[data-download]').href = url;
    $('#download-label').textContent = 'Download for Mac';
    $('#file-info').textContent = 'Version ' + version + ' · DMG · ' +
      (asset.size / 1e6).toFixed(1) + ' MB · Apple silicon · macOS 14+';
  }).catch(() => { /* The link already goes to the latest GitHub release. */ });

  // Four actual readings from the versioned benchmark. No interpolation.
  json('./data/benchmarks.json').then(data => {
    const points = [30,50,80,100].map(level => data.gpu.find(row => row.level === level));
    if (!data.measured || data.app_version !== '1.1.0' ||
        points.some(p => !p || !(p.power_w > 0) || !(p.gflops > 0))) throw new Error('Unexpected dataset');
    const base = points[3];
    const slider = $('#power');
    function update() {
      const point = points[slider.valueAsNumber];
      const throughput = Math.round(100 * point.gflops / base.gflops);
      const label = point.level === 100 ? 'Off' : point.level + '%';
      slider.style.setProperty('--fill', (100 * slider.valueAsNumber / 3) + '%');
      slider.setAttribute('aria-valuetext', label);
      $('#level').textContent = label;
      $('#watts').textContent = point.power_w.toFixed(1) + ' W';
      $('#throughput').textContent = throughput + '%';
      $('#w-bar').style.width = (100 * point.power_w / base.power_w) + '%';
      $('#t-bar').style.width = throughput + '%';
    }
    slider.disabled = false;
    slider.addEventListener('input', update);
    update();
  }).catch(() => {
    $('#sample').textContent = 'Showing the 50% setting from the M4 Max synthetic GPU test with v1.1.0. Open the full guide for more data.';
  });

  // Rounded estimates in docs/ai-models.md for a 4-bit model, 8K context.
  const sizes = {8: 6.5, 32: 21, 70: 43};
  const picks = document.querySelectorAll('[data-size]');
  for (const button of picks) button.addEventListener('click', () => {
    for (const item of picks) item.setAttribute('aria-pressed', String(item === button));
    $('#gb').textContent = '≈' + sizes[button.dataset.size] + ' GB';
  });

  if ('IntersectionObserver' in window && !matchMedia('(prefers-reduced-motion: reduce)').matches) {
    const observer = new IntersectionObserver(entries => {
      for (const entry of entries) if (entry.isIntersecting) {
        entry.target.classList.add('visible');
        observer.unobserve(entry.target);
      }
    }, { rootMargin: '0px 0px 70px' });
    document.querySelectorAll('.chapter, .finale').forEach(section => {
      if (section.getBoundingClientRect().top > innerHeight) {
        section.classList.add('appear');
        observer.observe(section);
      }
    });
  }
})();
