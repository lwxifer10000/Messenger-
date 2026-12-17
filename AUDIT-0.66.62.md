# Verificări pentru Messenger 0.66.62

Versiunea este destinată testării pe Android 12+ ARM64. Verificările de mai jos nu înlocuiesc un audit extern de securitate sau testele între telefoane.

## Transportul mesajelor

- Am eliminat clientul MQTT, configurarea adreselor, abonamentele automate, probele și transferul apelurilor între brokeri.
- La pornire, Messenger curăță tabela de relee vechi și rescrie preferințele SimpleX care conțineau câmpuri pentru brokeri. Am verificat păstrarea profilului, selecției de contacte și datelor de asociere într-o bază de test.
- Testele cu două instanțe Messenger și transport simulat acoperă trimiterea refuzată, încărcarea blocată, întreruperea rețelei și revenirea pe date mobile. Confirmarea de la releu nu înlătură mesajul din coadă. La reluare am verificat că destinatarul vede o singură copie.
- Codul Meshtastic identifică în continuare pachetele marcate de firmware ca venind prin MQTT pentru a le exclude. Avertismentul despre stație și comanda de oprire a legăturii sale sunt independente de transportul Messenger.

## Apeluri

Raportul de pe Pixel 10a descrie o închidere după câteva secunde, în timpul unui apel pe Wi-Fi Aware. Fără un jurnal Android cu eroarea nu putem determina cauza exactă.

- Între clienții compatibili, un apel local poate funcționa audio fără inițializarea RingRTC. Testele simulează cererea video de la oricare dintre participanți, pierderea primei cereri și refuzul accesului la cameră.
- Pentru conexiuni locale, negocierea acceptă adrese private IPv4 și, între clienți compatibili, adrese IPv6 locale din FE80::/64. Testele resping adrese publice, nume DNS, identificatori de interfață și adrese IPv4 mapate în IPv6.
- Serviciul Android pentru sesiunile media RingRTC este privat și rulează în procesul separat `:ringrtc`. Comunicarea cu interfața folosește Binder. Cadrele video trec prin suprafețe Android. Testele JVM verifică formatul datelor de control și limitele de dimensiune.
- Am simulat eșecul serviciului video în interfața Flutter și am verificat că apelul rămâne activ în modul audio. Nu am provocat o cădere nativă pe un dispozitiv. Disponibilitatea unei rute video pe Wi-Fi Aware depinde și de interfețele oferite de Android către WebRTC.

## Pachetul Android

- Analiza Dart a trecut fără probleme. Au trecut 227 de teste JVM și 974 de teste Flutter. Aceste teste nu includ conectarea la relee publice, testarea unui operator mobil sau apeluri între dispozitive fizice.
- APK-ul de test reutilizează bibliotecile și resursele versiunii 0.66.61 ARM64. Am recompilat codul Dart, Java și Kotlin și am actualizat manifestul. Compararea fișierelor din APK-uri a identificat modificări numai în `libapp.so`, `classes6.dex`, manifest și semnătură. Manifestul adaugă serviciul privat fără a cere permisiuni noi.
- Pachetul conține numai biblioteci ELF AArch64. Toate cele 12 biblioteci au segmente încărcabile aliniate la cel puțin 16 KiB. Biblioteca SimpleX corespunde sumei SHA-256 din `tool/simplex/android.sh`. Verificarea DEX nu a găsit referințe la Google Play Services, Google Play Core sau Firebase.
- Am verificat semnătura APK-ului și certificatul cheii de test. Amprenta SHA-256 este `9fec8def5509917e6a1abb0a018e56691df9f3e034ae832ffd2204306fb532d6`.

## Verificări pe telefoane

Pe ambele telefoane actualizate, începe un apel audio local și lasă-l activ cel puțin 30 de secunde. Pornește apoi video de pe telefonul care a primit apelul, oprește camera și încheie apelul. Repetă cu rolurile inversate. Separat, testează un mesaj și un apel cu un telefon pe date mobile și celălalt pe Wi-Fi. Verifică dacă mesajul trimis cât timp destinatarul este offline ajunge o singură dată după reconectare.
