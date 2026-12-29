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
  c.font = (font.startsWith('Georgia') ? 'italic ' : '') + sz + 'px ' + font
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
const line = (c, x, y, a, b, col, w = 1) => {
  c.beginPath()
  c.moveTo(x, y)
  c.lineTo(a, b)
  c.lineWidth = w
  c.strokeStyle = col
  c.stroke()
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
function disc(c, x, y, r, accent) {
  c.save()
  c.translate(x, y)
  c.fillStyle = '#12131c'
  c.shadowBlur = 36
  c.shadowColor = '#0509168f'
  c.shadowOffsetX = -8
  c.shadowOffsetY = 10
  c.beginPath()
  c.arc(0, 0, r, 0, Math.PI * 2)
  c.fill()
  c.shadowColor = 'transparent'
  c.clip()
  c.fillStyle = ramp(c, -r, -r * 0.2, r, r * 0.24, '#121220', '#424264', '#0b0b15', '#2c3143', '#050917')
  c.fillRect(-r, -r, 2 * r, 2 * r)
  for (let j = 0; j < 230; j++) {
    c.beginPath()
    c.arc(0, 0, r - j * 0.86, 0, Math.PI * 2)
    c.strokeStyle = j % 2 ? '#000000a0' : '#d1e2ff52'
    c.lineWidth = 0.68
    c.stroke()
  }
  c.beginPath()
  c.arc(0, 0, r * 0.324, 0, 6.29)
  c.fillStyle = accent
  c.fill()
  c.beginPath()
  c.arc(0, 0, r * 0.04, 0, 6.29)
  c.fillStyle = '#161825'
  c.fill()
  c.restore()
}
function sleeve(c, img, x, y, w, angle) {
  c.save()
  c.translate(x, y)
  c.rotate((angle * Math.PI) / 180)
  c.shadowColor = '#030419ac'
  c.shadowBlur = 35
  c.shadowOffsetX = -6
  c.shadowOffsetY = 22
  c.drawImage(img, 0, 0, w, (w * img.height) / img.width)
  c.shadowColor = 'transparent'
  line(c, 1, 1, w - 2, 1, '#fff8', 1)
  line(c, 1, 1, 1, (w * img.height) / img.width - 2, '#fff5', 1)
  c.restore()
}
function signature(c, mark, lines, x = 86, y = 264, h = 126) {
  glow(c, 323, y - 6, 512, 355, '#070a20ac', '#080c1a00')
  logo(c, mark, x, y, h)
  lines.forEach((str, j) =>
    text(c, str, x + 4, y + h * 0.5 + 77 + 63 * j, 53, 'Body', '#eef0ff', -0.035)
  )
}

function ramp(c, x, y, u, v, ...stops) {
  return shade(c.createLinearGradient(x, y, u, v), stops)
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
      signature(c, mark, ['What’s on repeat?'], 80, 222, 118)
      disc(c, 583, 711, 249, '#eead81')
      for (const [i, [x, y, width, angle]] of [
        [72, 502, 360, -11],
        [321, 445, 369, 6],
      ].entries()) {
        const record = data.records.findIndex((album) => album.art === data.featured[i])
        sleeve(c, await bitmap(data.sleeves[record]), x, y, width, angle)
      }
      device(c, await bitmap(music), 1184, 65, 595, 6)
      break
    case 'listening':
      signature(c, mark, ['Your listening history,', 'one month at a time.'], 82, 267, 124)
      device(c, await bitmap(month), 1100, 72, 616, -5)
      break
    case 'slate':
    case 'paper':
      c.save()
      c.translate(1600, 0)
      c.scale(-1, 1)
      c.drawImage(await bitmap(data.coast), 0, 0, 1600, 800)
      c.restore()
      const wash = data.discs[icon][1]
      c.fillStyle = ramp(
        c,
        24,
        0,
        1560,
        0,
        '#101329',
        [0.33, '#12142bed'],
        [0.63, '#171d4470'],
        '#13163800'
      )
      c.fillRect(0, 0, 1600, 800)
      glow(c, 310, 670, 710, 320, wash + '52', wash + '00')
      signature(c, mark, [], 78, 182, 116)
      text(c, '“' + data.book.line + '”', 75, 332, 46, 'Georgia,serif', '#fff3da', -0.035)
      sleeve(c, await bitmap(data.jacket), 256, 397, 245, -7)
      device(c, await bitmap(data.readers[Number(slate)]), 990, 68, 518, 5)
      break
    default:
      throw Error('Unknown scene ' + scene)
  }
  const url = canvas.toDataURL('image/jpeg', 0.94)
  rendered.set(id, url)
  return url
}
