# Avisos y atribuciones

Este proyecto es un port a iOS de **ZazaMoving** (https://github.com/abeloris/ZazaMoving), licenciado bajo
GPL-3.0-or-later. Esta obra derivada se distribuye bajo la misma licencia (ver `LICENSE`).

El original se basa en **Roue Libre** (mgdx, GPLv3). El estilo del mapa (`Resources/map/style.json`) y las teselas
(`Resources/map/zaragoza.mbtiles`) proceden del original.

## Datos

- Mapa: © colaboradores de OpenStreetMap, licencia ODbL 1.0 — https://www.openstreetmap.org/copyright
- Estaciones, postes y paradas: datos abiertos del Ayuntamiento de Zaragoza.
- Disponibilidad Bizi: feed GBFS de Bizi Zaragoza.
- Tiempos de bus: Avanza Zaragoza.
- Horarios del tranvía de respaldo: Transitous.

## Fuentes tipográficas (SIL Open Font License 1.1)

- Atkinson Hyperlegible — `Resources/licences/OFL-AtkinsonHyperlegible.txt`
- Bricolage Grotesque — `Resources/licences/OFL-BricolageGrotesque.txt`

## Bibliotecas

- MapLibre Native (BSD-2-Clause) — https://github.com/maplibre/maplibre-native

## Rutas en bici: CoMaps (Apache-2.0)

`Packages/ZazaCore/Sources/ZazaCore/BikeModel.swift` y el enrutador de `StreetGraph.swift` adaptan el modelo de bici y las
penalizaciones de giro de CoMaps / Organic Maps (`libs/routing_common/bicycle_model.cpp`, `libs/routing/edge_estimator.cpp`),
igual que el original. Avisos: `Resources/licences/NOTICE-CoMaps.txt` y `Resources/licences/Apache-2.0-CoMaps.txt`.

## Más datos y servicios

- Red de bus (`Resources/bus/network.json`): GTFS de Avanza Zaragoza (Punto de Acceso Nacional), generada por el original.
- Calles (`Resources/streets/graph.bin`): © colaboradores de OpenStreetMap (ODbL), generada por el original.
- Rutas: Transitous (MOTIS). Direcciones: Photon (komoot) y Nominatim, con datos de OpenStreetMap.
- Avisos: RSS de "Alteraciones del servicio" de Avanza y paneles de las paradas del tranvía (Ayuntamiento de Zaragoza).
