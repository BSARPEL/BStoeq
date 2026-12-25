// Shared by the pages. The address of a page says what it shows: ?lang=en|tr&theme=light|dark
const asked = new URLSearchParams(location.search)
const lang = asked.get('lang'), theme = asked.get('theme'), turkish = lang === 'tr', dark = theme === 'dark'
document.documentElement.lang = lang
document.documentElement.classList.toggle('dark', dark)

// The raw pictures of the app, drawn by make.sh
const wanted = new Set()
const raw = file => { const address = `../../../.build/pictures/shots/${file}.png`; wanted.add(address); return address }
const shot = name => raw(`${name}-${lang}-${theme}`)
// Every page ends with this. draw.sh throws the picture away if the message is missing.
const finish = () => Promise.all([...wanted].map(address => new Promise((there, missing) => {
  Object.assign(new Image(), { onload: there, onerror: () => missing(Error(`${address} is missing. make.sh draws it.`)), src: address })
}))).then(() => console.log('The page is complete'))

const px = styles => Object.entries(styles).map(([name, value]) => `${name}:${typeof value === 'number' ? value + 'px' : value}`).join(';')
// One element as text; numbers in `styles` are pixels
const box = (styles, inner = '', kind = '') => `<div class="${kind}" style="${px(styles)}">${inner}</div>`

// A window of the app at scale `s`; the ground cuts off what is longer than the picture
const appWindow = (page, left, top, s) =>
  box({ '--s': String(s), left, top, width: 1060 * s, height: 900 * s, 'background-image': `url(${shot('window-' + page)})` }, '<i></i><i></i><i></i>', 'window')

// The ring of the converter as a circle of 280 points at scale `k`, cut out of its picture of 448 points
const ring = (left, top, k, shadow, size = 280 * k) => {
  const from = -(224 * k - size / 2)
  return box({ position: 'absolute', left, top, width: size, height: size, 'border-radius': '50%', 'box-shadow': shadow,
    background: `url(${shot('ring')}) no-repeat`, 'background-size': `${448 * k}px auto`, 'background-position': `${from}px ${from}px` })
}

// Small figures of a menu bar, drawn for these pictures, on a field of 20 × 19 (the battery: 25 × 19)
const figures = {
  cloud: '<path d="M5.5 14.5a3.6 3.6 0 0 1 .3-7.2 5 5 0 0 1 9.6 1 3.2 3.2 0 0 1-.4 6.2Z"/>',
  lines: '<path d="M3.5 5.5h13M3.5 9.5h13M3.5 13.5h8.5"/>',
  sun: '<circle cx="10" cy="9.5" r="3.1"/><path d="M10 2.6v1.3M10 15.1v1.3M3.1 9.5h1.3M15.6 9.5h1.3M5.1 4.6l.9.9M14 13.5l.9.9M14.9 4.6l-.9.9M6 13.5l-.9.9"/>',
  half: `<circle cx="10" cy="9.5" r="6"/><path d="M10 3.5a6 6 0 0 ${dark ? 1 : 0} 0 12Z" style="fill:currentColor;stroke:none"/>`,
  battery: '<rect x="1" y="4.6" width="20" height="10" rx="3"/><rect x="3" y="6.6" width="13" height="6" rx="1.4" style="fill:currentColor;stroke:none"/><path d="M23.4 8.2v2.8"/>'
}
const figure = (name, left, scale = 1, color = 'var(--ink)') => {
  const wide = name === 'battery' ? 25 : 20
  return `<svg style="left:${left}px;width:${wide * scale}px;color:${color}" viewBox="0 0 ${wide} 19">${figures[name]}</svg>`
}

// The pointer with three dragged photos: position and slope of each, then its sky, sun and hill
const photos = (left, top, scale) => {
  const photo = ([x, y, slope, sky, sun, hill]) => `<g transform="translate(${x} ${y}) rotate(${slope} 22 16)"><rect width="46" height="34" rx="3.5" fill="#fff"/>
    <g transform="translate(2.5 2.5)"><rect width="41" height="29" rx="1.8" fill="${sky}"/><circle cx="30" cy="8.5" r="3.8" fill="${sun}"/>
    <path d="M0 22 11 11l9 9 6-5.5 15 12.5v.2a1.8 1.8 0 0 1-1.8 1.8H1.8A1.8 1.8 0 0 1 0 27.2Z" fill="${hill}"/></g></g>`
  return `<svg style="position:absolute;left:${left}px;top:${top}px;overflow:visible;transform:scale(${scale});transform-origin:0 0;filter:drop-shadow(0 3px 5px rgba(20,10,60,.28))" width="80" height="70" viewBox="0 0 80 70">
    <g opacity=".94">${[[22, 25, 10, '#8fd0f5', '#f6c667', '#3d8f6b'], [16, 20.5, 4, '#ffb58c', '#fff1c9', '#8a4f86'], [10, 16, -3, '#9fd8ff', '#ffe9a8', '#4f9b5f']].map(photo).join('')}</g>
    <path d="M2.2 1.5v19.2l4.5-4.3 3 7 3.3-1.4-3-6.9h6.2Z" fill="#111" stroke="#fff" stroke-width="1.5" stroke-linejoin="round"/></svg>`
}
