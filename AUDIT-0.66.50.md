# Messenger 0.66.50 · Verificarea apelurilor audio și video

## Voce pe o legătură cu întârzieri variabile

Canalul WebRTC pentru apeluri permite livrarea în altă ordine și nu cere retransmisii. Prin MQTT, operațiile asincrone de decriptare pot termina în altă ordine, chiar dacă TCP livrează datele în ordine. Versiunea anterioară trecea direct la următorul număr de secvență și respingea pachetul precedent dacă acesta sosea mai târziu.

Messenger 0.66.50 păstrează temporar cel mult un pachet autentificat când observă că lipsește exact un pachet de voce pe ruta prin internet. Temporizatorul are o durată de cel mult 18 ms, scurtată în funcție de timpul scurs de la ultima redare și de durata pachetului. Un pachet următor eliberează imediat coada. Expirarea permite compensarea golului prin Opus. Schimbarea conexiunii WebRTC și închiderea apelului anulează așteptarea. Verificarea sesiunii împiedică redarea dintr-o legătură retrasă.

Testele acoperă ordinea la redare, dublurile, un pachet modificat, un pachet sosit prea târziu, expirarea după 4 sau 18 ms, trecerea pe altă conexiune și închiderea apelului. Numărul de pachete lipsă indică goluri în secvență, inclusiv pachete care pot să fi fost abandonate înainte de transmitere. Nu măsoară direct pierderea de pe rețeaua operatorului.

## Două instanțe Messenger în laborator

Am folosit SimpleX Chat 7.1.7 și un server SMP local pentru semnalizare, aiortc pentru WebRTC și un server Mosquitto 2.0.21 local cu TLS pentru proba MQTT. Cele două instanțe au transmis simultan imagini JPEG de 1280 × 720, cu câte 40.660 de octeți pe cadru, și tonuri de 350 și 400 Hz codificate cu Opus la 48 kHz. Testul verifică decodarea în ambele sensuri. Ținta pentru voce a fost 48 kbps.

În proba WebRTC am întârziat deliberat al șaselea și al șaptelea pachet audio din fiecare grup de 15 cu 24 și respectiv 48 ms, înainte de livrarea către Messenger. Următorul pachet putea ajunge astfel înaintea celui precedent. La citirea contoarelor, un receptor recuperase 11 pachete și înregistrase un pachet lipsă, iar celălalt recuperase 12 și nu înregistrase niciunul lipsă. Proba MQTT a rulat fără întârzieri introduse artificial.

| Rută | Cadre primite pe secundă | Timp dus-întors în ms |
|---|---|---|
| SimpleX cu WebRTC | 14, 24, 24, 23 | 7, 10, 7, 6 |
| MQTT | 19, 20, 19, 19 | 68, 59, 52, 72 |

Valorile provin din patru citiri consecutive la o secundă după activarea HD, în sensul A → B. Aceste măsurători acoperă transmisia unui cadru de test repetat. Ecranul și camera fizică nu sunt incluse.

## Compresia camerei

În modul prin internet, telefonul calculează o țintă de dimensiune pentru JPEG din intervalul dorit între cadre și limita de trafic deja folosită de aplicație. Camera adaptează gradual calitatea JPEG pentru cadrul următor. Păstrează estimări separate pentru cele trei trepte de rezoluție. Limita strictă rămâne 60.000 de octeți pe cadru. Pe rețeaua locală se păstrează mecanismul anterior.

Într-o probă separată am folosit funcțiile Kotlin compilate ale aplicației și codificatorul JPEG ImageIO pe JVM. Am deplasat o imagine de test de 1280 × 720 cu patru pixeli la fiecare cadru și am adăugat zgomot determinist între cadrele 16 și 45. Fiecare serie conține 60 de cadre identice între variante, cu aceeași calitate inițială de 76.

| Algoritm | Dimensiune medie în octeți | Cadre peste 41.510 octeți |
|---|---:|---:|
| Regula din 0.66.49 | 49.643 | 56 |
| Ținta WebRTC de 41.510 octeți | 40.117 | 14 |
| Ținta MQTT de 41.180 de octeți | 39.852 | 10 |

Pragul comun de comparație corespunde ritmului maxim WebRTC. Pe acest material, reducerea medie a fost de aproximativ 19–20%. Compresia mai mare poate elimina detalii fine. Proba nu măsoară calitatea vizuală percepută și nu prezice economia de trafic pe telefon. Android folosește un alt codificator JPEG.

## Verificări și limite

Au trecut 996 de teste Flutter și 213 teste JVM. Analiza Dart pentru lib, test și tool/simplex a trecut fără probleme. Cele două probe de transmisie și cele două verificări vizuale din [ghid](VERSIUNE-0.66.50.md) sunt separate.

APK-ul Android cu codul 6650 folosește același certificat de test ca 0.66.49. Nu s-au adăugat permisiuni. Cele 24 de resurse ale pictogramei au rămas identice. Am verificat noile funcții în codul nativ și în cele trei variante Flutter compilate. Scanarea DEX nu a găsit referințe la Google Play Services, Google Play sau Firebase.

D8 a semnalat că lipsesc unele superclase Java din biblioteca Android de referință. Fișierul classes6.dex din APK corespunde celui compilat. Pachetul păstrează resurse și biblioteci precompilate din Ripplo 0.64.0, SimpleX Chat 7.1.7 și WebRTC SDK 144.7559.15. Integrarea SimpleX pentru Android necesită ARM64.

Instalarea, redarea efectivă prin difuzor, claritatea vocii, captura video pe telefoane reale și comportamentul pe 4G, 5G, TURN și relee publice rămân de verificat.

SHA-256 pentru APK

```text
4b356ad39c59c3f969c41e0b55ab0b35bb098054805699bb84240e937037f711
```
