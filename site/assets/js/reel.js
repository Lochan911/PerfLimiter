/* A film with its own poster, one version for wide and one for tall windows. Nothing loads before the visitor presses play, and nothing plays by itself.
   Without this file the browser's own controls and the sources in the page do the same work. */
import { $, $$ } from './lib.js';

const all = [];
/* One film at a time, and none that nobody can see. */
const away = new IntersectionObserver((list) => { for (const { target: v, isIntersecting } of list) if (!isIntersecting && !v.paused && document.pictureInPictureElement !== v) v.pause(); });
export function watch(video) { all.push(video); away.observe(video); video.addEventListener('play', () => all.forEach((o) => { if (o !== video) o.pause(); })); }

export function reel(figure) {
  const video = $('video', figure), button = $('.reel-play', figure), sources = $$('source', video), track = $('track', video), note = $('.film-error', figure.parentNode);
  const tall = matchMedia(sources[0].media); let started = false;
  const choose = () => {
    if (started) return;
    const file = sources[tall.matches ? 0 : 1].src; video.src = file; track.src = file.replace(/\.mp4$/, '.vtt');
    $$('[data-file]', figure.parentNode).forEach((a) => { a.href = file; });
  };
  const play = () => { video.controls = true; video.focus({ preventScroll: true }); video.play().catch(() => { /* the visible controls remain */ }); };
  choose(); tall.addEventListener('change', choose);
  video.controls = false; button.hidden = false; button.addEventListener('click', play);
  video.addEventListener('play', () => { started = true; figure.classList.add('on'); button.hidden = true; video.controls = true; });
  video.addEventListener('error', () => { video.controls = true; button.hidden = true; note.hidden = false; });
  watch(video);
  return play;
}
