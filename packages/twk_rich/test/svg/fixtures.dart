// The SVG documents the reader's golden pixels are of, each 10 × 10.
const fixtures = <String, String>{
  'rects': '''
<svg xmlns="http://www.w3.org/2000/svg" width="10" height="10">
  <rect x="1" y="1" width="4" height="3" fill="#f00"/>
  <rect x="3" y="3" width="5" height="5" fill="blue" fill-opacity="0.5"/>
  <rect x="0" y="8" width="10" height="2" rx="1" fill="rgb(0,128,0)"
      stroke="black" stroke-width="0.5"/>
</svg>''',
  'shapes': '''
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 20 20" width="10" height="10">
  <g fill="none" stroke="#333" stroke-width="2" stroke-linejoin="round">
    <circle cx="6" cy="6" r="4"/>
    <polyline points="12,2 18,2 18,8"/>
    <line x1="2" y1="18" x2="18" y2="12" stroke="#c0c"/>
  </g>
  <polygon points="12,12 18,18 12,18" fill="orange" transform="translate(-1 0)"/>
</svg>''',
  'gradients': '''
<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink"
    viewBox="0 0 10 10" width="10" height="10">
  <defs>
    <linearGradient id="a" x2="1" y2="0">
      <stop offset="0" stop-color="red"/>
      <stop offset="1" stop-color="blue"/>
    </linearGradient>
    <linearGradient id="b" xlink:href="#a" gradientTransform="rotate(90 0.5 0.5)"/>
    <radialGradient id="c" cx="0.5" cy="0.5" r="0.5">
      <stop offset="0" stop-color="#fff"/>
      <stop offset="1" stop-color="#000" stop-opacity="0"/>
    </radialGradient>
  </defs>
  <rect width="10" height="5" fill="url(#a)"/>
  <rect y="5" width="5" height="5" fill="url(#b)"/>
  <circle cx="7.5" cy="7.5" r="2.5" fill="url(#c)"/>
</svg>''',
  'paths': '''
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10" width="10" height="10">
  <path d="M1 1h4v2H1z m6 0 l2 2 -2 2 z" fill="#0a0" fill-rule="evenodd"/>
  <path d="M1 9 Q5 4 9 9" stroke="#00f" stroke-width="1" fill="none" stroke-linecap="round"/>
  <path d="M2 5 a1.5 1.5 0 1 1 3 0 a1.5 1.5 0 1 1 -3 0" fill="#f80"/>
</svg>''',
};
