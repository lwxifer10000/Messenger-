# Messenger 0.66.61 · Verificarea apelurilor HD

Am pornit de la 0.66.60, commit `5566924`. RingRTC 2.78.2 rămâne singurul motor video. Messenger cere captură 1280 × 720, maximum 30 FPS și modul de date normal. Aplicația păstrează permisiunile, restricțiile LAN și regula de folosire exclusivă a releului TURN când a fost selectată.

## Redarea imaginii primite

Versiunea anterioară putea elimina cadrele mai recente după două trimiteri consecutive către suprafața de redare. Acum imaginea primită folosește funcția de actualizare cu cheie unică din EglThread. După ce Flutter confirmă că preia cadrele, aplicația poate amâna următorul schimb de buffere până când Flutter confirmă din nou. În acest interval, imaginea desenată cel mai recent o înlocuiește pe cea în așteptare. Aplicația nu păstrează o listă de cadre decodate. La lipsa confirmării, un temporizator programat la 34 ms solicită redeschiderea. Planificarea Android și încărcarea GPU pot adăuga întârziere.

Previzualizarea camerei are propriul mecanism de limitare. Reconectarea resetează intervalul de măsurare pentru imaginea primită. Schimbarea rețelei raportate și avertismentul de încărcare lentă nu repornesc camera. Aceste informații provin din [interfața RingRTC](https://github.com/signalapp/ringrtc/blob/v2.78.2/src/android/api/org/signal/ringrtc/CallManager.java). În lipsa identificării adaptorului, interfața folosește ruta cunoscută de Messenger. [Semnalul de bandă redusă](https://github.com/signalapp/ringrtc/blob/v2.78.2/src/rust/src/core/connection.rs) poate lipsi la fluctuații scurte sau repetate.

## Stabilirea legăturii

Mesajele de control criptate pornesc cu un interval de confirmare de 160 ms pe LAN și 450 ms pe internet. Anterior, ambele porneau de la 350 ms. Pentru confirmările următoare se folosesc timpul până la răspuns și variația lui. Mesajele retransmise nu intră în această estimare. Rămân cel mult cinci încercări și un timp total de așteptare de 3,25–5 secunde pe mesaj. Aceste valori privesc negocierea, nu latența media. SimpleX și MQTT pot transporta semnalizarea. RingRTC gestionează transmisia media și adaptarea la congestie.

## Rezultatele verificărilor

- Analiza statică Dart a trecut. Au trecut 225 de teste JVM, inclusiv testele de redare, temporizare și reconectare.
- Într-o simulare separată pe JVM am folosit clasa EglThread din biblioteca RingRTC a aplicației, cu o coadă Android simulată. La consum regulat am observat 1.800 de actualizări din 1.800. După cadrul inițial 0 și o rafală 1–6, ordinea de afișare a fost 0, 1, 6. La lipsa confirmării următoare, declanșarea temporizatorului a permis continuarea cu 8 și 9. Simularea verifică ordinea actualizărilor, fără cameră, GPU sau rețea reale.
- În suita Flutter au trecut 1.028 de teste din prima. O verificare nouă citea eticheta înainte ca Flutter să redeseneze ecranul. După corectarea sincronizării testului, toate cele 66 de verificări reluate pentru apeluri, traduceri și capturi au trecut.
- Am compilat codul Kotlin, Java și Dart și am folosit componentele precompilate și resursele păstrate în 0.66.60. Am verificat separat pachetele ARM64 și ARMv7, semnăturile, manifestul decodat, versiunile bibliotecilor și diferențele față de APK-urile 0.66.60. D8 a emis avertismente privind superclase Java absente din biblioteca de referință. Compilarea standard prin Gradle și instalarea pe dispozitive fizice rămân neverificate.
- Nu am măsurat întârzierea cap la cap, rata cadrelor pe un ecran real, calitatea vizuală sau consumul de baterie în apeluri reale pe Wi-Fi și date mobile.

[Instalare și scenarii de verificare](VERSIUNE-0.66.61.md)
