# Verificări tehnice pentru Messenger 0.66.71

## Apeluri audio și video

[Gestionarea apelului](lib/core/call_manager.dart) verifica mai întâi dacă sesiunea media nativă era încă marcată ca activă. O legătură locală rămasă în listă putea întârzia recuperarea. La pierderea sesiunii, calea normală de eroare închidea camera și cerea o nouă apăsare.

- [Recuperarea WebRTC](lib/core/messenger_rtc.dart) verifică acum întreruperea recepției și în cazul sesiunilor media Android. Pentru o conexiune celulară validată, pragul inițial de așteptare este de 650 ms dacă vecinul Wi-Fi a dispărut, respectiv 1 250 ms dacă este încă afișat. Aceste praguri se verifică periodic. Ele nu reprezintă durata reconectării.
- La o schimbare a rețelei în timpul negocierii inițiale după acceptare, reîncercarea ICE poate aștepta revenirea unei rute valide, în limita timpului disponibil pentru conectare.
- La mutarea unui apel local acceptat pe internet, aplicația folosește un nou identificator de transport și păstrează cheia apelului, contoarele de criptare și identificatorul apelului. Condiția acordului ambelor telefoane pentru transferul pe internet se păstrează.
- [Controlerul video](lib/core/call_video.dart) păstrează obiectivul și cererea locală de captură. Dacă utilizatorul oprește camera ori trece la audio în timpul mutării, sesiunea nouă respectă alegerea. Pornirea camerei rămâne supusă permisiunilor Android și vizibilității aplicației.

[Testele de recuperare](test/call_recovery_test.dart) folosesc interfața Android simulată. [Testele de integrare](test/internet_calls_test.dart) includ legături locale care dispar ori rămân raportate după schimbarea rețelei, pierderea Wi-Fi în timpul conectării, protejarea unei legături încă funcționale, oprirea camerei și închiderea unui apel în curs de reconectare.

## Confirmări de livrare

[Destinatarul](lib/core/messenger_internet.dart) verifică identitatea expeditorului și mesajul salvat în baza de date. [Coada de confirmări](lib/core/messenger_mobile.dart) reține identificatorii necesari până când SimpleX raportează trimiterea confirmării. Sunt permise cel mult patru încercări simultane. După o eroare, aplicația poate alege o altă rută asociată și mărește progresiv timpul dintre încercări. La repornire verifică din nou contactul și existența mesajului. Dezactivarea și eliminarea contactului curăță confirmările asociate.

Dacă după opt secunde un mesaj a fost preluat de releu și confirmarea lipsește, expeditorul poate cere din nou confirmarea printr-un pachet autentificat, fără să retrimită textul. Destinatarul răspunde pentru mesajele salvate de la acel expeditor. Deschiderea chatului și starea de citire nu intră în această verificare. Testele acoperă [prima încercare nereușită și pierderea răspunsului](test/simplex_test.dart) și [repornirea cu un mesaj necitit](test/internet_calls_test.dart).

## Fotografii în conversație

[Interfața](lib/ui/components/chat_document.dart) deschide automat transferul unei fotografii de până la 20 MiB doar când conversația individuală a contactului verificat este vizibilă și deblocată, fără apel activ. Pentru un contact neverificat sau o imagine mai mare, utilizatorul inițiază vizualizarea. Conexiunile directe pot dezvălui adresa IP interlocutorului. Transferul necesită ca ambele telefoane să fie online și să poată negocia WebRTC.

[Codul Android](android/app/src/main/java/io/github/nahida4479/ripplo/bridge/ChatPhoto.kt) folosește un fișier temporar privat și verifică imaginea prin decodare. Păstrează în istoric fișierul original pentru JPEG, PNG, GIF sau WebP în limita a 20 MiB, 16 megapixeli și 5 000 de pixeli pe latură. Pentru alte imagini compatibile se generează o copie JPEG de cel mult 2 560 de pixeli pe latura lungă. Sunt respinse imaginile care depășesc 200 de megapixeli. Pentru o fotografie mare, vizualizarea presupune transferul întregului fișier, urmat de crearea copiei locale. Documentele și videoclipurile rămân în fluxul de salvare explicită.

[Transferul](android/app/src/main/java/io/github/nahida4479/ripplo/mesh/DirectFile.kt) așteaptă confirmarea scrierii fotografiei în istoricul criptat înainte de confirmarea finală. Autorizația Android de scriere într-un dosar public nu este necesară pentru această cale. [Testele native](android/app/src/test/java/io/github/nahida4479/ripplo/mesh/DirectFileTest.kt) verifică inclusiv refuzul confirmării la o eroare de stocare. [Testele interfeței](test/document_view_test.dart) verifică vizibilitatea chatului, limita de descărcare automată și alegerea vizualizării în aplicație.

## Rezultate și limite

Analiza statică Dart a trecut. Au trecut **1 028 teste Flutter și 251 de teste JVM**.

Am verificat arhiva APK, manifestul și semnătura cu Android apksigner. Pachetul `org.meshchat.messenger` are codul 6671, SDK minim 31, SDK țintă 36 și biblioteci exclusiv ARM64. Certificatul coincide cu cel din 0.66.70. Am recompilat codul Flutter și Android păstrând resursele și bibliotecile terțe din 0.66.70. Permisiunile din manifest au rămas aceleași. Verificarea codului DEX nu a identificat referințe la Google Play Services sau Firebase.

- SHA-256 al certificatului de test `9fec8def5509917e6a1abb0a018e56691df9f3e034ae832ffd2204306fb532d6`
- SHA-256 al APK-ului `af1773482904fd45451ad438ab7311440cd3ec996b7463fa4aab28bc75049016`

Nu am avut două dispozitive fizice Android ARM64. Testele folosesc rețele, camere și interfețe de sistem simulate. Durata reală a pauzei la schimbarea rețelei, compatibilitatea cu operatorul, decodarea pe fiecare model și comportamentul Android când limitează activitatea în fundal necesită verificări pe dispozitive.
