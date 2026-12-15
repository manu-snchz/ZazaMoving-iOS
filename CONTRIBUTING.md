# Contribuir

¡Gracias! Unas pautas para que todo encaje:

- **Núcleo primero.** La lógica (parsers, rutas, navegación, ubicaciones, avisos) va en `Packages/ZazaCore`, sin
  UIKit ni SwiftUI, con tests. Se prueba con `cd Packages/ZazaCore && swift test` (también funciona en Linux).
- **La app** (`App/`, `Widget/`, `Shared/`) sólo pinta y conecta. El proyecto de Xcode no se versiona: se genera
  con `xcodegen generate` a partir de `project.yml`. Si añades ficheros, no hace falta tocar nada más.
- **Textos**: nunca a fuego en las vistas. Añade la clave en español e inglés a `tools/make_strings.py` y ejecuta
  `python3 tools/make_strings.py`, que regenera `Resources/Localizable.xcstrings`.
- **Fuentes de datos**: las APIs del Ayuntamiento, Avanza, Transitous y Photon no son oficiales para terceros. Los
  parsers deben ser tolerantes: un campo raro no puede tirar la app.
- **Privacidad**: sin cuentas, sin analíticas, sin rastreadores. La ubicación no sale del móvil salvo lo que se
  envía a Transitous o Photon al buscar una ruta o una dirección.
- **Licencia**: al contribuir aceptas publicar tu código bajo GPL-3.0-or-later, como el resto del proyecto.
