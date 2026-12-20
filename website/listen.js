const play = document.querySelector('#play')
const clip = document.querySelector('#excerpt')
const timeline = document.querySelector('.timeline')
const progress = document.querySelector('#progress')
const seek = document.querySelector('#seek')
const clock = document.querySelector('#time')
const fallback = document.querySelector('#fallback')

function formatTime(seconds) {
  return `${Math.floor(seconds / 60)}:${String(seconds % 60).padStart(2, '0')}`
}

function update() {
  const playing = !clip.paused && !clip.ended
  play.classList.toggle('playing', playing)
  play.setAttribute('aria-label', playing ? 'Pause Knotwork' : 'Play Knotwork')
  if (!Number.isFinite(clip.duration)) return
  const total = Math.round(clip.duration)
  const elapsed = clip.ended ? total : Math.floor(clip.currentTime)
  const ranges = clip.seekable
  seek.disabled = !ranges.length || ranges.end(ranges.length - 1) === 0
  seek.max = progress.max = clip.duration
  seek.value = progress.value = clip.ended ? clip.duration : clip.currentTime
  seek.setAttribute('aria-valuetext', `${formatTime(elapsed)} of ${formatTime(total)}`)
  clock.textContent = `${formatTime(elapsed)} / ${formatTime(total)}`
}

function showFallback() {
  play.hidden = timeline.hidden = true
  fallback.hidden = false
}

for (const event of ['durationchange', 'progress', 'canplay', 'play', 'pause', 'timeupdate', 'ended']) {
  clip.addEventListener(event, update)
}
clip.addEventListener('error', showFallback)
seek.addEventListener('input', () => {
  clip.currentTime = seek.valueAsNumber
  update()
})
play.addEventListener('click', () => {
  if (!clip.paused) return clip.pause()
  clip.play().catch(error => {
    if (error.name !== 'AbortError') showFallback()
  })
})
if (!clip.error) {
  play.hidden = timeline.hidden = false
  fallback.hidden = true
  update()
}
