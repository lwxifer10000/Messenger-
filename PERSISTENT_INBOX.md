# Recepția în fundal

Pe telefonul destinatar se configurează profilul, contactul și permisiunile inițiale. Se activează Retransmitere în fundal în Setări → Rețea. Android afișează notificarea serviciului, în funcție de permisiunile de notificare.

## Comportament

- MeshService folosește un singur motor local și politica START_STICKY. La închiderea ferestrei, o sesiune deja inițializată poate continua prin același motor Flutter cât timp serviciul este activ și procesul există. Deschiderea ferestrei recuperează motorul. Nu se deschide o a doua bază de date.
- Când ecranul e blocat, Opener procesează pachetele locale. Textele și descriptorii eligibili sunt scriși criptat în inbox și sincronizați pe disc înainte de a fi predați către Flutter. O identificare locală unică păstrează înregistrarea până la confirmarea din istoricul Messenger. Dacă motorul lipsește, mesajele locale rămân pentru import la deschidere. Primirea nu marchează mesajul citit.
- După repornire și prima deblocare, receptorul Android poate porni numai componentele locale dacă retransmiterea este activă, descoperirea locală nu este oprită și există o identitate locală protejată. La prima instalare nu există o identitate de reluat. Fără un proces Flutter activ, serviciul nu reinițializează SimpleX, Tor sau Briar. Pentru acestea poate fi necesară redeschiderea Messenger.
- Force stop, economisirea agresivă, restricțiile OEM, permisiunile revocate, lipsa unui traseu, un inbox plin și lipsa spațiului pot întârzia sau împiedica livrarea. Nu sunt solicitate permisiuni noi, excepții automate de baterie sau treziri periodice suplimentare.

## Validare pe dispozitive, încă necesară

Pe două telefoane de test A și B, înregistrați separat ora trimiterii, a notificării, a confirmării de salvare și a citirii. Cu B blocat, trimiteți texte cu ID-uri diferite prin LAN, Bluetooth, apoi prin internet, cu B în fundal și după eliminarea din Recente. Deschideți conversația doar după verificarea notificării și a stării pe A. Verificați o singură copie în istoric, notificări mascate conform setărilor și accesul protejat de App Lock.

Repetați după pierderea rețelei, Doze, închiderea procesului, repornire urmată de prima deblocare, dezactivarea retransmiterii și pauza dispozitivelor apropiate. În cazul recepției locale după repornire, testați importul ulterior inclusiv după încă o oprire a procesului. Verificați lipsa pornirii automate după force stop. Măsurați consumul pe Android standard și GrapheneOS.

## Verificări locale

- flutter analyze fără probleme. 83 de teste Flutter trecute în rularea secvențială pentru inbox_recovery, delivery_recovery, reading_size, privacy_settings, i18n și simplex. Prima rulare paralelă s-a blocat și a fost întreruptă.
- Gradle testFullReleaseUnitTest a trecut cu 297 de teste JVM, inclusiv 11 pentru Inbox și 2 pentru politica de reluare. Nu s-au rulat teste pe dispozitive Android.
- assembleFullRelease a generat un APK de verificare nesemnat org.meshchat.messenger 0.66.114+6714 arm64-v8a, SHA-256 756676c97a232f57c3bd1c613d2091b0fde9c43d5af1c22b5cd2acb96ec88da7. Verificări ZIP și zipalign 16 KiB reușite. Serviciul și receptorul BOOT_COMPLETED apar în manifestul APK-ului.
