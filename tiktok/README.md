# Vídeos de TikTok de Víbora Fantasy

Herramienta interna para hacer los vídeos animados (no forma parte de la app).

- `ejemplo-lima.html`: vídeo de referencia (Pablo Lima entrena a Galán y Chingotto). Es el estilo que gusta: 1080×1920, fondo oscuro con pista, golpes de cámara, glitch entre escenas, líneas de velocidad, cromos 3D con barrido de luz, cierre con «¿Te atreves?» y logo de Víbora.
- La página expone `window.render(t)` (t en segundos) y se pinta fotograma a fotograma: nada depende del reloj.
- `render.js`: `node render.js prueba video.html` saca fotogramas clave en `clave/`; `node render.js x video.html` saca los 30 fps en `fr/`. Cambia `DUR` (segundos) y la lista de tiempos de prueba dentro del archivo.
- Codificar: `ffmpeg -y -framerate 30 -i fr/f%04d.jpg -c:v libx264 -pix_fmt yuv420p -crf 18 -movflags +faststart video.mp4`
- Fotos de jugadores (PNG recortados): `https://media.padelapi.org/player-api/<nombre-apellido>.webp` (p. ej. `alejandro-galan`), convertidas a PNG con Pillow en una carpeta `img/`.

Reglas: no inventar datos ni porcentajes; citar la fuente de la noticia en pantalla; nada de logos de Premier Padel ni de presentarse como oficial; sin usuarios reales de la app.
