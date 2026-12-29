const $ = (id) => document.getElementById(id)
const tabs = (id, entries, select, image = null) => {
  $(id).replaceChildren(
    ...entries.map((s, n) => {
      const b = document.createElement('button')
      if (image) {
        const el = new Image()
        el.alt = ''
        el.src = image[n]
        el.className = 'tile'
        b.append(el)
      }
      b.append(s)
      b.onclick = () => select(n)
      return b
    })
  )
}
function toggle(id, index) {
  Array.from($(id).children).forEach((el, n) =>
    el.setAttribute('aria-pressed', n === index ? 'true' : 'false')
  )
}
const looks = ['library', 'together', 'music', 'listening', 'reader'],
  titles = ['Library', 'Music + books', 'Music', 'Listening', 'Reader']
const labels = [
  'Music Home and Listening',
  'Music Home and the book reader',
  'Music Home with recently played albums and recommendations',
  'Monthly listening history',
  'Illustrated book reader',
]
const themes = data.themes
const download = (id, url, name) => {
  const a = $(id)
  a.href = url
  a.download = name
}
let revision = 0,
  t = 0,
  layout = 0,
  paper = 0,
  chosen = 0,
  section = 0
const kind = () =>
  layout === 4 ? ['paper', 'slate'][paper] : layout === 1 && paper ? 'togetherdark' : looks[layout]
const key = () => t + '-' + kind()
const slug = () => '#look=' + key() + (paper && layout !== 1 && layout !== 4 ? '-slate' : '')
const bannerName = () => 'Jukebox-' + themes[t] + '-' + kind() + '.jpg'
const channel = typeof BroadcastChannel === 'function' ? new BroadcastChannel('jukebox-artwork') : null
function changed() {
  render()
  if (channel) channel.postMessage([t, layout, paper])
}
if (channel)
  channel.onmessage = (e) => {
    const a = e.data
    if (
      Array.isArray(a) &&
      a.length === 3 &&
      a.every((n, i) => Number.isInteger(n) && n >= 0 && n < [themes.length, looks.length, 2][i])
    ) {
      ;[t, layout, paper] = a
      chosen = data.icons.indexOf(themes[t])
      render()
    }
  }
function readHash() {
  if (location.hash === '#icons' || location.hash === '#covers') {
    section = location.hash === '#icons' ? 2 : 1
    return
  }
  let m = location.hash.match(/^#look=([0-9]+)\-([a-z0-9_]+)/)
  if (m && Number(m[1]) < themes.length) {
    t = Number(m[1])
    layout = ['paper', 'slate'].includes(m[2])
      ? 4
      : m[2] === 'togetherdark'
        ? 1
        : Math.max(0, looks.indexOf(m[2]))
    paper = Number(m[2] === 'slate' || m[2] === 'togetherdark' || location.hash.endsWith('-slate'))
    chosen = data.icons.indexOf(themes[t])
    section = 0
  }
}
readHash()
window.addEventListener('hashchange', () => {
  readHash()
  render()
})

const viewer = $('viewer'),
  sections = ['show', 'art', 'icons']
function page(n) {
  section = n
  render()
  window.scrollTo({ top: 0, behavior: 'instant' })
}
tabs('nav', ['Showcase', 'Cover art', 'Icon guide'], page)
$('home').onclick = () => page(0)
tabs(
  'looks',
  themes,
  (i) => {
    t = i
    chosen = data.icons.indexOf(themes[i])
    changed()
  },
  themes.map((name) => data.pngs[data.icons.indexOf(name)])
)
tabs('reading', ['Paper', 'Slate'], (i) => {
  paper = i
  changed()
})
tabs('paper', ['Paper', 'Slate'], (i) => {
  paper = i
  changed()
})
tabs('scenes', titles, (i) => {
  layout = i
  changed()
})
tabs(
  'picks',
  data.icons,
  (i) => {
    chosen = i
    const index = themes.indexOf(data.icons[i])
    if (index >= 0) {
      t = index
      changed()
    } else renderIcon()
  },
  data.pngs
)
for (const b of $('picks').children) b.className = 'preset'
let pool = [],
  idx = 0
function go(step) {
  idx = (idx + step + pool.length) % pool.length
  const [src, main, extra, filename] = pool[idx]
  $('big').style.maxHeight = src === data.jacket ? '68dvh' : ''
  $('big').src = src
  $('big').alt = main
  $('vtitle').textContent = main
  $('meta').textContent = extra
  download('savebig', src, filename)
}
function lightbox(items, n = 0) {
  pool = items
  idx = n
  go(0)
  $('prev').hidden = $('next').hidden = pool.length < 2
  viewer.showModal()
}
$('prev').onclick = () => go(-1)
$('next').onclick = () => go(1)
$('quit').onclick = () => viewer.close()
viewer.onclick = (e) => {
  if (e.target === viewer) viewer.close()
}
viewer.onkeydown = (e) => {
  if (['ArrowLeft', 'ArrowRight'].includes(e.key)) {
    go(e.key === 'ArrowLeft' ? -1 : 1)
    e.preventDefault()
  }
}
const recordArt = data.records.map(({ title, artist, featuredArtist }, i) => [
  data.sleeves[i],
  title,
  featuredArtist ? artist + ' feat. ' + featuredArtist : artist,
  title.replaceAll('/', '-') + '.webp',
])
download('epub', data.epub, data.book.title + '.epub')
const byline = new Intl.ListFormat('en').format(data.book.authors)
const jacket = [data.jacket, data.book.title, byline, data.book.title + '.webp']
const artwork = [...recordArt, jacket]
const portraits = Object.entries(data.portraits).map(([artist, src]) => [
  src,
  artist,
  'Artist portrait',
  artist.replaceAll('/', '-').replace(/\.+$/, '') + '.webp',
])
function artworkGrid(id, entries, slides) {
  for (const [i, [src, title, byline]] of entries.entries()) {
    const button = document.createElement('button')
    const image = new Image()
    image.src = src
    image.alt = ''
    const name = document.createElement('span')
    name.textContent = title
    button.append(image, name)
    if (id === 'sleeves') {
      const artist = document.createElement('small')
      artist.textContent = byline
      button.append(artist)
    }
    button.onclick = () => lightbox(slides, i)
    $(id).append(button)
  }
}
artworkGrid('sleeves', recordArt, artwork)
artworkGrid('artists', portraits, portraits)
$('book').alt = data.book.title + ' by ' + byline
$('bookname').textContent = data.book.title
$('byline').textContent = byline
$('excerpt').textContent = data.book.chapters[0].paragraphs[0]
for (const chapter of data.book.chapters) {
  const heading = document.createElement('h3')
  heading.textContent = chapter.name
  $('story').append(heading)
  for (const [index, paragraph] of chapter.paragraphs.entries()) {
    const p = document.createElement('p')
    p.textContent = paragraph
    $('story').append(p)
    if (chapter === data.book.chapters[0] && index === 0) {
      const landscape = new Image()
      landscape.src = data.coast
      landscape.alt = data.book.illustration
      $('story').append(landscape)
    }
  }
}
$('book').src = data.jacket
$('enlargebook').onclick = () => lightbox(artwork, recordArt.length)
$('booklink').onclick = (e) => {
  e.preventDefault()
  $('novel').scrollIntoView({ block: 'center' })
  $('enlargebook').focus({ preventScroll: true })
}
$('seeReader').href = '#reader'
$('seeReader').onclick = (e) => {
  e.preventDefault()
  layout = 4
  section = 0
  changed()
  window.scrollTo(0, 0)
}
const plates = ['Signature.jpg', 'Construction.png', 'Color.jpg'].map((n, i) => [
  data.plates[i],
  ['Jukebox signature', 'Shape and scale', 'Color relationships'][i],
  'Jukebox',
  n,
])
;['wordmark', 'construction', 'colormap'].forEach((id, i) => {
  $(['lockup', 'grid', 'colors'][i]).src = plates[i][0]
  $(id).onclick = () => lightbox(plates, i)
})
download('guide', data.zip, 'Jukebox-Iconography.zip')
download('mark', data.mark, 'Jukebox-Mark.svg')
download('iconszip', data.fullset, 'Jukebox-Icons.zip')
function renderIcon() {
  const name = data.icons[chosen],
    palette = data.discs[chosen]
  $('chosenname').textContent = name
  $('chosen').src = data.pngs[chosen]
  $('discinfo').replaceChildren(
    ...palette.flatMap((color) => {
      const swatch = document.createElement('i')
      swatch.style.backgroundColor = color
      return [swatch, color + ' ']
    })
  )
  $('discinfo').setAttribute(
    'aria-label',
    'Top disc ' + palette[0] + ', middle disc and curl ' + palette[1]
  )
  toggle('picks', chosen)
  download('vector', data.vectors[chosen], name + '.svg')
  download('raster', data.pngs[chosen], name + '.png')
}

function phones(container, items, cap = items.length) {
  $(container).replaceChildren(
    ...items.slice(0, cap).map(([src, title], n) => {
      const el = document.createElement('button'),
        frame = document.createElement('div'),
        image = new Image(),
        caption = document.createElement('div')
      frame.className = 'screen'
      frame.append(image)
      image.alt = ''
      image.src = src
      caption.className = 'caption'
      caption.textContent = title + ' ↗'
      el.append(frame, caption)
      el.onclick = () => lightbox(items, n)
      return el
    })
  )
}

$('strip').onclick = async () => {
  const ticket = revision
  const src = await detailStrip(t, paper)
  if (ticket !== revision) return
  const format = src.startsWith('data:image/webp') ? 'webp' : 'png'
  const name = themes[t] + '-' + (paper ? 'Slate' : 'Paper')
  lightbox([[src, 'Inside Jukebox', 'Music, Listening and Reader', 'Jukebox-' + name + '.' + format]])
}

function render() {
  $('reading').hidden = ![1, 4].includes(layout)
  toggle('reading', paper)
  $('paper').hidden = !$('reading').hidden
  sections.forEach((id, i) => ($(id).hidden = section !== i))
  toggle('nav', section)
  toggle('looks', t)
  toggle('paper', paper)
  toggle('scenes', layout)
  $('brand').src = data.mark
  if (data.preview) {
    $('readme').href = data.preview + slug()
    $('film').href = 'Jukebox.mp4'
  }
  $('banner').alt = themes[t] + ' · ' + labels[layout]
  const index = t,
    active = layout,
    mode = paper
  const ticket = ++revision
  $('save').removeAttribute('href')
  $('save').setAttribute('aria-disabled', 'true')
  $('openbanner').disabled = true
  makeBanner(index, kind())
    .then((url) => {
      if (ticket !== revision) return
      $('banner').src = url
      download('save', url, bannerName())
      $('save').removeAttribute('aria-disabled')
      $('openbanner').disabled = false
    })
    .catch((error) => {
      $('banner').alt = 'Could not load this banner.'
      console.error(error)
    })
  $('openbanner').onclick = async () => {
    const items = await Promise.all(
      titles.map(async (title, i) => {
        const name = i === 4 ? (mode ? 'slate' : 'paper') : i === 1 && mode ? 'togetherdark' : looks[i]
        return [
          await makeBanner(index, name),
          title,
          themes[index] + ' · 1,600 × 800',
          'Jukebox-' + themes[index] + '-' + name + '.jpg',
        ]
      })
    )
    if (ticket === revision) lightbox(items, active)
  }
  $('selected').textContent = themes[t] + ' theme · ' + (paper ? 'Slate' : 'Paper') + ' pages'
  const group = [
    [data.screens[t][0], 'Music Home', themes[t], themes[t] + '-Music.webp'],
    [data.screens[t][1], 'Listening', themes[t], themes[t] + '-Listening.webp'],
    [data.readers[paper], 'Reader', data.book.title, 'Reader-' + (paper ? 'Slate' : 'Paper') + '.webp'],
    [data.settings[paper], 'Reading preferences', paper ? 'Slate' : 'Paper', 'Reading-preferences.webp'],
  ]
  phones('screens', group, 3)
  renderIcon()
}
render()
