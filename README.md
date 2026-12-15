# ZazaMoving para iOS

**Bizi, bus y tranvía de Zaragoza en una app libre, sin publicidad y sin rastreadores.**

Port nativo a iOS (SwiftUI) de [ZazaMoving](https://github.com/abeloris/ZazaMoving), la app de Android que junta las
estaciones Bizi, los postes del autobús urbano y las paradas del tranvía en un solo mapa, con tiempos en directo, rutas y
navegación paso a paso.

![iOS 17+](https://img.shields.io/badge/iOS-17%2B-blue) ![Swift 5.9](https://img.shields.io/badge/Swift-5.9-orange)
![Licencia GPL-3.0](https://img.shields.io/badge/licencia-GPL--3.0--or--later-green)

## Funciones

**Mapa y paradas**
- Mapa de Zaragoza sin conexión (MapLibre), con carriles bici, en claro y oscuro.
- Estaciones Bizi con bicis y anclajes libres (el color dice si hay pocas), postes de bus y paradas del tranvía.
- Tiempos en directo de bus y tranvía. Cada dato tiene una fuente de respaldo: bus (Avanza → portal municipal),
  tranvía (portal municipal → horario de Transitous), Bizi (GBFS → portal municipal).
- Recorrido de cada línea de bus dibujado en el mapa.
- Favoritos con sus tiempos, ordenados por cercanía o a mano.

**Buscar y guardar**
- Buscador de calles, sitios y paradas (Photon y Nominatim, datos de OpenStreetMap).
- Mantener pulsado el mapa: nombre del sitio, guardarlo, cómo llegar, compartir y paradas cercanas.
- Ubicaciones guardadas con carpetas e iconos. Se importan de GPX, KML o KMZ y se exportan a KMZ, compatibles con la
  app Android, CoMaps y Organic Maps.

**Rutas y navegación**
- Cómo llegar a pie, en tranvía, en bus urbano y en Bizi, saliendo ahora o a otra hora, con filtros por modo.
- El bus se calcula en el propio móvil (Avanza no publica horarios): con los tiempos en directo si se sale ya, o con la
  frecuencia de la línea.
- La Bizi va por carril bici y los tramos a pie siguen las calles (rutas calculadas en el móvil con datos de OSM).
- Navegación: qué toca en cada momento, tiempos en directo en la parada, aviso antes de bajar, cronómetro y tarifas de
  la Bizi según tu abono y cambio de estación si la tuya se llena o se vacía.
- Sigue funcionando con el móvil bloqueado, con una Live Activity en la pantalla de bloqueo y la Dynamic Island.

**Avisos**
- Desvíos y cortes de Avanza e incidencias de los paneles del tranvía, en su pestaña y en la ficha de cada parada.

**Extras de iOS**
- Widget de una parada (pantalla de inicio y de bloqueo); al tocarlo se abre la parada.
- Live Activity para seguir una parada.
- Atajo de Siri: *"Próximos en Plaza España con ZazaMoving"*.
- Español e inglés, VoiceOver.

## Privacidad

Sin cuentas, sin anuncios, sin analíticas. Tu ubicación, tus favoritos y tus ubicaciones guardadas no salen del
móvil. Sólo al buscar una dirección o calcular una ruta se envía esa búsqueda a [Photon](https://photon.komoot.io),
[Nominatim](https://nominatim.openstreetmap.org) o [Transitous](https://transitous.org).

## Compilar

Hace falta un Mac con Xcode 15.4 o posterior y [XcodeGen](https://github.com/yonaskolb/XcodeGen). El proyecto de Xcode
no se guarda en el repositorio: se genera a partir de `project.yml`.

```bash
brew install xcodegen
git clone https://github.com/<tu-usuario>/ZazaMoving-iOS.git
cd ZazaMoving-iOS
xcodegen generate
open ZazaMoving.xcodeproj
```

1. En *Signing & Capabilities* de los dos targets (`ZazaMoving` y `ZazaWidgets`) elige tu equipo (sirve un Apple ID
   gratuito).
2. Si el bundle id `es.zazamoving.ios` ya está cogido, cámbialo en `project.yml` y cambia igual el App Group en
   `project.yml`, `Config/*.entitlements` y `SharedStorage.appGroup`. El App Group comparte favoritos y paradas con el
   widget.
3. Elige tu iPhone (con el modo desarrollador activado) o un simulador con iOS 17+ y pulsa ▶︎.

Tests del núcleo (no necesitan Xcode ni simulador; también funcionan en Linux):

```bash
cd Packages/ZazaCore && swift test
```

La integración continua (`.github/workflows/ci.yml`) pasa los tests y compila la app sin firmar en cada push.

## Cómo está hecha

```
Packages/ZazaCore/   Núcleo en Swift puro, con tests: lectores de cada fuente, búsqueda, rutas (Transitous,
                     planificador de bus, calles para bici y a pie), navegación, ubicaciones (GPX/KML/KMZ), avisos
App/                 La app en SwiftUI: mapa (Map/), pantallas (Views/), rutas y navegación (Journey/),
                     ubicaciones (Places/), atajos de Siri (Intents/)
Widget/              Extensión: widget y Live Activities
Shared/              Código común a la app y la extensión
Resources/           Estilo y teselas del mapa, red de bus, calles, fuentes, cadenas es/en, icono
tools/make_strings.py  Regenera los catálogos de cadenas
```

Correspondencia con el original (Kotlin): `core/` → `Packages/ZazaCore`, `app/data` → repositorios y servicios de
`ZazaCore`, `app/ui` → `App/`, `widget/` → `Widget/`.

## Límites conocidos

- **Live Activities**: las actualiza la propia app, así que sólo llegan mientras iOS la mantiene en marcha (navegando sí,
  porque usa la ubicación en segundo plano). Sin un servidor de notificaciones push no se pueden actualizar con la app
  cerrada; el original tampoco tiene servidor.
- **Widget**: iOS decide cuándo lo recarga.
- Las APIs del Ayuntamiento, Avanza y Transitous no son oficiales para apps de terceros y pueden cambiar: los lectores son
  tolerantes y tienen tests con respuestas reales.
- Aún no portado del original: tiempos del tranvía dibujados en el mapa, comercios al acercar el mapa y diagnóstico de
  conexión.

## Créditos

- App original: [ZazaMoving](https://github.com/abeloris/ZazaMoving), basada en
  [Roue Libre](https://github.com/mgdx/RoueLibre) de mgdx (GPLv3): estilo del mapa, teselas, red de bus y de calles.
- Datos de transporte: datos abiertos del Ayuntamiento de Zaragoza, Bizi Zaragoza (GBFS) y Avanza Zaragoza.
- Mapa, calles y direcciones: © [colaboradores de OpenStreetMap](https://www.openstreetmap.org/copyright) (ODbL), vía
  Photon y Nominatim. Rutas: [Transitous](https://transitous.org).
- Rutas en bici: modelo adaptado de [CoMaps](https://codeberg.org/comaps/comaps) (Apache 2.0).
- Fuentes Atkinson Hyperlegible y Bricolage Grotesque (SIL OFL 1.1). Mapa con [MapLibre Native](https://maplibre.org) (BSD-2).

Detalle de licencias y avisos en [`NOTICE.md`](NOTICE.md).

## Licencia

[GPL-3.0-or-later](LICENSE), igual que el original: puedes usarla, modificarla y compartirla, pero si distribuyes una
versión tiene que ser con su código y bajo la misma licencia. Para contribuir, mira [`CONTRIBUTING.md`](CONTRIBUTING.md).
