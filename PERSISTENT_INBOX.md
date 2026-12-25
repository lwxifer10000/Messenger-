# Recepția în fundal

Pe telefonul destinatar se configurează profilul, contactul și permisiunile inițiale. Se activează Retransmitere în fundal în Setări → Rețea. Android afișează notificarea serviciului, în funcție de permisiunile de notificare.

## Comportament

- MeshService folosește un singur motor local și politica START_STICKY. La închiderea ferestrei, o sesiune deja inițializată poate continua prin același motor Flutter cât timp serviciul este activ și procesul există. Deschiderea ferestrei recuperează motorul. Nu se deschide o a doua bază de date.
- Când ecranul e blocat, Opener procesează pachetele locale. Textele și descriptorii eligibili sunt scriși criptat în inbox și sincronizați pe disc înainte de a fi predați către Flutter. O identificare locală unică păstrează înregistrarea până la confirmarea din istoricul Messenger. Dacă motorul lipsește, mesajele locale rămân pentru import la deschidere. Primirea nu marchează mesajul citit.
- După repornire și prima deblocare sau la recrearea serviciului de către Android, MeshService poate relua motorul Flutter prin inboxMain. Sunt necesare retransmiterea activă, serviciul în prim-plan, identitatea autentificată din Keystore și corespondența cu identitatea motorului local. Pornirea nu activează descoperirea dispozitivelor apropiate și nu acordă permisiuni Android.
- Motorul reîncarcă profilul și abonamentele SimpleX deja configurate, cu politicile de transport existente. Confirmarea de pornire nu atestă conectarea la releu. La erori de comunicare cu Android, se încearcă de cel mult trei ori verificarea. Dacă lipsește autorizarea, inițializarea normală așteaptă deschiderea aplicației.
- Activitatea Android preia același motor. Autentificarea pentru ecranul blocat și funcțiile care depind de fereastră așteaptă revenirea în prim-plan. Oprirea forțată din setările Android poate împiedica reluarea până la deschiderea manuală.
- Economisirea agresivă, restricțiile OEM, permisiunile revocate, lipsa unui traseu, un inbox plin și lipsa spațiului pot întârzia sau împiedica livrarea. Nu sunt solicitate permisiuni noi, excepții automate de baterie sau treziri periodice suplimentare.

## Validare pe dispozitive, încă necesară

Pe două telefoane de test A și B, înregistrați separat ora trimiterii, a notificării, a confirmării de salvare și a citirii. Cu B blocat, trimiteți texte cu ID-uri diferite prin LAN, Bluetooth, apoi prin internet, cu B în fundal și după eliminarea din Recente. Deschideți conversația doar după verificarea notificării și a stării pe A. Verificați o singură copie în istoric, notificări mascate conform setărilor și accesul protejat de App Lock.

Repetați după pierderea rețelei, Doze, închiderea procesului, repornire urmată de prima deblocare, dezactivarea retransmiterii și pauza dispozitivelor apropiate. În cazul recepției locale după repornire, testați importul ulterior inclusiv după încă o oprire a procesului. Verificați lipsa pornirii automate după force stop. Măsurați consumul pe Android standard și GrapheneOS.

## Probe de acceptare pentru reluarea internetului

Folosiți un contact deja asociat și retrageți accesul la rutele locale. Cu retransmiterea activată, reporniți B, deblocați o dată și nu lansați Messenger. Trimiteți de pe A înainte și după revenirea conexiunii la internet. Verificați o singură notificare, păstrarea mesajului, confirmarea și absența marcării automate ca citit. Repetați cu blocarea aplicației, retransmiterea oprită și profilul Maximum Privacy fără Tor disponibil. Testați separat recrearea normală a serviciului și oprirea forțată. Oprirea forțată nu trebuie ocolită.

## Verificări istorice 0.66.114

- flutter analyze fără probleme. 83 de teste Flutter trecute în rularea secvențială pentru inbox_recovery, delivery_recovery, reading_size, privacy_settings, i18n și simplex. Prima rulare paralelă s-a blocat și a fost întreruptă.
- Gradle testFullReleaseUnitTest a trecut cu 297 de teste JVM, inclusiv 11 pentru Inbox și 2 pentru politica de reluare. Nu s-au rulat teste pe dispozitive Android.
- assembleFullRelease a generat un APK de verificare nesemnat org.meshchat.messenger 0.66.114+6714 arm64-v8a, SHA-256 756676c97a232f57c3bd1c613d2091b0fde9c43d5af1c22b5cd2acb96ec88da7. Verificări ZIP și zipalign 16 KiB reușite. Serviciul și receptorul BOOT_COMPLETED apar în manifestul APK-ului.
