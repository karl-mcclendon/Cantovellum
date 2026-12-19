const play = document.querySelector('#play')
const progress = document.querySelector('#progress')
const clock = document.querySelector('#time')
const versions = document.querySelectorAll('[data-clip]')
const fallback = document.querySelector('#fallback')
let clip = document.querySelector('#original')

function update() {
  const playing = !clip.paused
  play.classList.toggle('playing', playing)
  const version = clip.id === 'original'
    ? 'the original version of Waterside'
    : 'Waterside with the violin answering two beats later'
  play.setAttribute('aria-label', `${playing ? 'Pause' : 'Play'} ${version}`)
  progress.value = clip.ended ? progress.max : clip.currentTime
  clock.textContent = `0:0${Math.floor(progress.value)} / 0:07`
}

function start() {
  clip.play().catch(error => {
    if (error.name !== 'AbortError') fallback.hidden = false
  })
}

for (const version of versions) {
  const audio = document.getElementById(version.dataset.clip)
  for (const event of ['play', 'pause', 'timeupdate', 'ended']) {
    audio.addEventListener(event, update)
  }
  version.addEventListener('click', () => {
    clip.pause()
    clip = audio
    clip.currentTime = 0
    for (const button of versions) {
      button.setAttribute('aria-pressed', String(button === version))
    }
    start()
  })
}

play.addEventListener('click', () => clip.paused ? start() : clip.pause())
document.querySelector('.transport').hidden = false
fallback.hidden = true
