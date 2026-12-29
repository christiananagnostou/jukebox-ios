const assets = new Map()
async function bitmap(url) {
  if (!assets.has(url)) {
    const image = new Image()
    image.src = url
    assets.set(
      url,
      image.decode().then(() => image)
    )
  }
  return assets.get(url)
}
const rad = Math.PI / 180
function rr(c, x, y, w, h, r, color) {
  c.beginPath()
  c.roundRect(x, y, w, h, r)
  if (color) {
    c.fillStyle = color
    c.fill()
  }
}
function shade(g, stops) {
  for (let i = 0; i < stops.length; i++) {
    const v = stops[i]
    if (Array.isArray(v)) g.addColorStop(...v)
    else g.addColorStop(i / (stops.length - 1), v)
  }
  return g
}
function glow(c, x, y, w, h, ...stops) {
  c.save()
  c.translate(x, y)
  c.scale(w, h)
  c.fillStyle = shade(c.createRadialGradient(0, 0, 0, 0, 0, 1), stops)
  c.fillRect(-1, -1, 2, 2)
  c.restore()
}
function circle(c, x, y, r, col) {
  c.beginPath()
  c.arc(x, y, r, 0, 2 * Math.PI)
  c.fillStyle = col
  c.fill()
}
function label(c, txt, x, y, sz, font = 'Tight', col = '#fff9f1', tracking = -0.04) {
  c.save()
  c.fillStyle = col
  c.font = sz + 'px ' + font
  c.letterSpacing = sz * tracking + 'px'
  c.fillText(txt, x, y)
  c.restore()
}
function device(c, img, x, y, w, angle = 0) {
  c.save()
  c.translate(x, y)
  c.rotate(angle * rad)
  c.scale(w / 450, w / 450)
  c.translate(-225, 0)
  let h = (450 * 2796) / 1290
  c.save()
  c.shadowColor = '#080100c0'
  c.shadowBlur = 55
  c.shadowOffsetX = -17
  c.shadowOffsetY = 28
  rr(c, -17, -17, 484, h + 34, 81, '#080609')
  c.restore()
  const metal = shade(c.createLinearGradient(-10, 0, 470, 25), [
    '#594841',
    [0.018, '#ffe3ce'],
    [0.054, '#63534d'],
    [0.105, '#f3ded1'],
    [0.21, '#57433b'],
    [0.55, '#24191a'],
    [0.82, '#bd9486'],
    [0.92, '#ffefd2'],
    [0.976, '#403033'],
    [1, '#ddb69e'],
  ])
  for (let [l, t, ht] of [
    [-20, 164, 44],
    [-20, 246, 76],
    [-20, 338, 76],
    [461, 272, 122],
  ])
    rr(
      c,
      l,
      t,
      9,
      ht,
      4,
      shade(c.createLinearGradient(0, t, 0, t + ht), ['#eedeca', '#4c392f', '#aa846d', '#281916'])
    )
  rr(c, -17, -17, 484, h + 34, 81, '#120d0c')
  rr(c, -16, -16, 482, h + 32, 80, metal)
  rr(c, -12, -12, 474, h + 24, 76, '#090708')
  rr(c, -10, -10, 470, h + 20, 74, '#000')
  rr(c, 0, 0, 450, h, 64)
  c.clip()
  c.imageSmoothingQuality = 'high'
  c.drawImage(img, 0, 0, 450, h)
  {
    rr(c, 158, 14, 134, 39, 19.5, '#000')
    circle(c, 272, 33.5, 7.2, '#0e0d11')
    circle(c, 272, 33.5, 5.5, '#090912')
    circle(c, 273, 32, 2.1, '#1b1b29')
  }
  c.restore()
}
const text = (c, txt, x, y, s, face = 'Body', color = '#fff', track = -0.016, align = 'left') => {
  c.save()
  c.textAlign = align
  label(c, txt, x, y, s, face, color, track)
  c.restore()
}
function logo(c, mark, x, mid, height, color = '#fbfbff') {
  c.save()
  c.imageSmoothingQuality = 'high'
  const size = height * 1.05
  c.font = size + 'px Tight'
  c.letterSpacing = size * -0.044 + 'px'
  const metrics = c.measureText('Jukebox')
  const ink = metrics.actualBoundingBoxAscent + metrics.actualBoundingBoxDescent
  const s = (ink * 1024) / 736
  c.drawImage(mark, x - (s * 176) / 1024, mid - s / 2, s, s)
  const nameX = x + ink * (672 / 736 + 0.24) + metrics.actualBoundingBoxLeft
  text(
    c,
    'Jukebox',
    nameX,
    mid + (metrics.actualBoundingBoxAscent - metrics.actualBoundingBoxDescent) / 2,
    size,
    'Tight',
    color,
    -0.044
  )
  c.restore()
}
function signature(c, mark, lines, x = 86, y = 264, h = 126) {
  glow(c, 323, y - 6, 512, 355, '#070a20ac', '#080c1a00')
  logo(c, mark, x, y, h)
  lines.forEach((str, j) =>
    text(c, str, x + 4, y + h * 0.5 + 77 + 63 * j, 53, 'Body', '#eef0ff', -0.035)
  )
}

const rendered = new Map()

async function makeBanner(index, scene) {
  const id = index + '-' + scene
  if (rendered.has(id)) return rendered.get(id)
  const canvas = document.createElement('canvas')
  canvas.width = 1600
  canvas.height = 800
  const c = canvas.getContext('2d')
  c.imageSmoothingQuality = 'high'
  await Promise.all([document.fonts.load('120px Tight'), document.fonts.load('53px Body')])
  const theme = data.themes[index]
  const icon = data.icons.indexOf(theme)
  const [mark, field] = await Promise.all([bitmap(data.marks[icon]), bitmap(data.fields[index])])
  c.drawImage(field, 0, 0, 1600, 800)
  const [music, month] = data.screens[index]
  const slate = scene === 'slate' || scene === 'togetherdark'
  switch (scene) {
    case 'library':
      signature(c, mark, ['Your Jellyfin library', 'on iPhone and iPad.'], 80, 263, 112)
      device(c, await bitmap(month), 1384, 168, 357, 4)
      device(c, await bitmap(music), 907, 85, 459, -4)
      break
    case 'together':
    case 'togetherdark':
      signature(c, mark, ['Your Jellyfin library', 'on iPhone and iPad.'], 76, 253, 107)
      device(c, await bitmap(data.readers[Number(slate)]), 1365, 147, 388, 4)
      device(c, await bitmap(music), 908, 90, 424, -4)
      break
    case 'music':
      signature(c, mark, ['Revisit an album.', 'Find a hidden gem.'], 82, 265, 122)
      device(c, await bitmap(music), 1150, 58, 445, 5)
      break
    case 'listening':
      signature(c, mark, ['Your listening history,', 'one month at a time.'], 82, 267, 124)
      device(c, await bitmap(month), 1100, 72, 616, -5)
      break
    case 'slate':
    case 'paper':
      signature(c, mark, ['Your books,', 'day or night.'], 82, 266, 124)
      device(c, await bitmap(data.readers[Number(slate)]), 1108, 65, 554, -4)
      break
    default:
      throw Error('Unknown scene ' + scene)
  }
  const url = canvas.toDataURL('image/jpeg', 0.94)
  rendered.set(id, url)
  return url
}

// These are crops in the 430-point capture grid. Preserve the original aspect ratio.
async function detailStrip(index, page) {
  const [home, month, reader] = await Promise.all([...data.screens[index], data.readers[page]].map(bitmap))
  const canvas = document.createElement('canvas')
  canvas.width = 2680
  canvas.height = 880
  const c = canvas.getContext('2d')
  c.scale(2, 2)
  c.imageSmoothingQuality = 'high'
  function crop(image, top, height, x, y, left = 0, width = 430) {
    const scale = image.width / 430
    c.save()
    rr(c, x, y, width, height, 26)
    c.clip()
    c.drawImage(image, left * scale, top * scale, width * scale, height * scale, x, y, width, height)
    c.restore()
  }
  crop(home, 324, 226, 0, 20)
  crop(home, 774, 54, 10, 294, 10, 410)
  crop(home, 838, 54, 10, 366, 10, 346)
  crop(home, 838, 54, 366, 366, 366, 54)
  crop(month, 425, 440, 455, 0)
  crop(reader, 55, 440, 910, 0)
  return canvas.toDataURL('image/webp', 0.94)
}
