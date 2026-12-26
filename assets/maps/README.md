# Harta inclusă în Messenger

Fișierul `earth.bin` este un set de date pentru orientare. Nu conține poziții de utilizatori. Afișarea hărții de bază nu contactează furnizorii de hărți.

- [Natural Earth](https://www.naturalearthdata.com/), scara 1 la 10 milioane, [domeniu public](https://www.naturalearthdata.com/about/terms-of-use/). Sunt incluse uscatul, lacurile, râurile, frontierele și localitățile la nivel mondial. Pentru zona României s-au adăugat drumuri și limite administrative. Datele au fost filtrate, simplificate, reproiectate și codificate în format binar.
- Localități din România © [GeoNames](https://www.geonames.org/), [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Am selectat localități din [RO.zip](https://download.geonames.org/export/dump/RO.zip), am normalizat diacritice, am folosit denumirea București pentru capitală și am ordonat etichetele după nivelul de zoom și populație. Licența datelor rămâne aplicabilă separat de licența AGPL a codului.

Harta este generalizată. Nu folosi contururile pentru stabilirea granițelor sau navigație de precizie. Proiecția Web Mercator limitează reprezentarea la aproximativ 85,05° nord și sud. Calculele distanței și direcției folosesc coordonatele geografice.

## Regenerare

Din rădăcina proiectului, cu Python 3 și modulul GDAL/OGR instalat, descarcă datele publice și rulează scriptul de conversie. Sursele se actualizează periodic. Sumele din `sources.sha256` identifică fișierele folosite pentru această versiune.

```sh
mkdir -p build/atlas
for item in physical/land physical/lakes physical/rivers_lake_centerlines cultural/admin_0_boundary_lines_land cultural/populated_places_simple cultural/roads cultural/admin_1_states_provinces_lines
do
  name=ne_10m_${item#*/}.zip
  curl -fsSL "https://naturalearth.s3.amazonaws.com/10m_${item%/*}/$name" -o "build/atlas/$name"
done
curl -fsSL https://download.geonames.org/export/dump/RO.zip -o build/atlas/RO.zip
(cd build/atlas && sha256sum --check ../../assets/maps/sources.sha256)
python3 tool/build_atlas.py build/atlas
```

## Detalii stradale opționale

Doar la confirmarea descărcării, Messenger cere de la [OpenFreeMap](https://openfreemap.org/) zona centrată pe hartă, până la 3 × 3 dale vectoriale la nivelul 14. Furnizorul vede IP-ul și zona. Profilul de confidențialitate maximă permite doar vizualizarea datelor locale. Se păstrează o singură zonă criptată în directorul aplicației. O descărcare validă o înlocuiește pe cea precedentă. Zona se poate șterge din meniul hărții stradale.

Date © [OpenStreetMap contributors](https://www.openstreetmap.org/copyright), ODbL 1.0, prin [OpenFreeMap](https://openfreemap.org/) și © [OpenMapTiles](https://openmaptiles.org/). Nivelurile 15–20 măresc datele vectoriale existente. Acoperirea depinde de contribuțiile locale.
