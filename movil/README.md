# Víbora Fantasy en App Store y Google Play

App nativa hecha con [Capacitor](https://capacitorjs.com): la misma web de Víbora dentro de una app de iPhone y Android, con funciones nativas encima.

- `capacitor.config.json`: identificador de la app (`com.viborafantasy.app`), nombre y URL que carga.
- `www/`: lo que lleva la app dentro: pantalla de carga y página «Sin conexión».
- `assets/`: icono y pantalla de inicio originales; de aquí salen todos los tamaños (`npm run iconos`).
- `android/` e `ios/`: los proyectos nativos generados por Capacitor.
- `.github/workflows/movil.yml`: compila las dos apps en GitHub cada vez que cambia algo en `movil/`.

> ⚠️ El identificador `com.viborafantasy.app` no se puede cambiar una vez publicada la app.

## Estado

| Paso | Estado |
|---|---|
| Proyecto iOS y Android, icono y pantalla de inicio | ✅ Hecho |
| Compilación automática en GitHub (sin firmar) | ✅ Hecho |
| Cuentas de Apple y Google | ⏳ Os toca a vosotros (abajo, paso a paso) |
| Avisos push nativos (OneSignal) | ✅ Código hecho · falta configurar OneSignal y Firebase (abajo) |
| «Iniciar sesión con Apple» (solo iPhone) | ✅ Código hecho · falta activarlo en Supabase (abajo) |
| Login con Google en la app (se abre en el navegador del móvil y vuelve a la app) | ✅ Código hecho · falta una URL en Supabase (abajo) |
| Funciones nuevas en la base de datos (`m_movil`, `m_push_movil`, `web_url` en `m_push`) | ⏳ En `supabase/manager.sql`, sin aplicar en producción |
| Firma y subida a TestFlight y Google Play | ⏳ Pendiente de las cuentas |
| Fichas de las tiendas (textos, capturas, privacidad) | ⏳ Pendiente |

## Lo que tenéis que hacer vosotros

Nunca peguéis contraseñas ni claves en el chat. Las claves se guardan en GitHub: repositorio → Settings → Secrets and variables → Actions → New repository secret.

### 1. Decidir: personal o empresa

- **Personal** (lo más rápido): sale el nombre de uno de vosotros como desarrollador. En Google obliga a una prueba cerrada de 14 días con 12 testers antes de publicar.
- **Empresa**: sale «Víbora Fantasy», pero hace falta una sociedad constituida y un número D-U-N-S, que tarda días o semanas.

### 2. Apple (99 $ al año)

1. Crear un Apple ID con la verificación en dos pasos activada.
2. Darse de alta en el Apple Developer Program: <https://developer.apple.com/programs/enroll/> (pide DNI y tarjeta; puede tardar 1–2 días).
3. En App Store Connect, aceptar los contratos y rellenar los datos fiscales y del banco.
4. Crear la app en App Store Connect con el identificador `com.viborafantasy.app`.
5. Crear una clave de API: App Store Connect → Usuarios y acceso → Integraciones → Claves de API → «+» con rol **App Manager**. Descargar el archivo `.p8` (solo se puede descargar una vez).
6. Guardar en GitHub estos secretos: `ASC_KEY_ID`, `ASC_ISSUER_ID` y `ASC_KEY_P8` (el contenido del archivo `.p8`).

### 3. Google Play (25 $, pago único)

1. Crear la cuenta de desarrollador: <https://play.google.com/console/signup> y verificar la identidad.
2. Crear la app «Víbora Fantasy» en Play Console.
3. Crear una cuenta de servicio para subir la app (Play Console → Configuración → Acceso a la API) y descargar su clave JSON.
4. Guardar en GitHub el secreto `PLAY_SERVICE_ACCOUNT_JSON` (el contenido del JSON).
5. La clave de firma de Android la genero yo y os digo cómo guardarla: si se pierde, no se puede actualizar la app.

### 4. Testers de Google (solo si la cuenta es personal)

Hacen falta **12 personas con Android** apuntadas a la prueba cerrada durante **14 días seguidos**. Sacadlas de los mánagers de la beta: solo tienen que dar su correo de Google y aceptar la invitación.

### 5. Configuración para avisos y logins (cuando tengáis las cuentas)

- **Supabase → Authentication → URL Configuration → Redirect URLs:** añadir `com.viborafantasy.app://login` (vuelta del login con Google).
- **Supabase → Authentication → Providers → Apple:** activarlo y poner `com.viborafantasy.app` en «Client IDs».
- **Firebase** (gratis, para avisos en Android): crear un proyecto, añadir una app Android `com.viborafantasy.app` y descargar `google-services.json`. Me lo pasáis por GitHub (va en `movil/android/app/`). Sin este archivo, activar los avisos en Android hace que la app se cierre.
- **OneSignal → Settings → Platforms:** añadir Apple iOS con la clave APNs (`.p8`, se crea en developer.apple.com → Keys) y Google Android con la cuenta de servicio de Firebase.

## Calendario

| Cuándo | Qué |
|---|---|
| Esta semana | Cuentas de Apple y Google creadas |
| Antes de Navidad | Push nativo, login con Apple y con Google, fichas de las tiendas |
| ~2 de enero | Empieza la prueba cerrada de Google (14 días) |
| ~5–8 de enero | Primera versión a revisión de Apple |
| ~20–25 de enero | Publicación en las dos tiendas |

## Probar en local

```bash
npm install
npx cap sync
```

La CLI de Capacitor 9 necesita Node 24.
