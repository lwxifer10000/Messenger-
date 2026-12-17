# Audit Messenger 0.66.73 · Android 12+ ARM64

[Instalare și teste pe două dispozitive](VERSIUNE-0.66.73.md) · [Modificări față de 0.66.72](https://github.com/lwxifer10000/Messenger-/compare/v0.66.72...v0.66.73)

Am verificat prioritar salvarea și confirmarea mesajelor, protecția datelor în jurnale, semnalizarea apelurilor, microfonul și comportamentul chatului în fundal. Tabelul descrie problemele identificate prin citirea codului și teste de regresie. Prioritatea estimează efectul asupra utilizatorului.

## Ce s-a corectat

| Prioritate | Situație observată | Comportament în 0.66.73 | Dovezi |
|---|---|---|---|
| Ridicată | O eroare la prima salvare putea lăsa un text sau o fotografie în chat și în coadă, deși mesajul nu era salvat. | Previzualizarea conversației se actualizează după scriere. La eroare se retrage mesajul, se încearcă ștergerea datelor parțiale și se restabilește conținutul nesalvat în editorul deschis dacă acesta este liber. | [Stocare, repornire și reîncercare](test/transfer_restart_test.dart) |
| Ridicată | Un mesaj primit în timpul apelului putea apărea citit înainte să fie vizibil. | Starea de citire se actualizează după ce ecranul de apel dispare și chatul este vizibil în prim-plan. | [Vizibilitatea conversației](test/chat_visibility_test.dart) |
| Ridicată | Microfonul putea rămâne ocupat de o înregistrare vocală în spatele apelului. | La apel, blocare sau ascunderea aplicației, înregistrarea în curs se anulează. O ridicare întârziată a degetului nu o trimite. Se oprește și redarea mesajului vocal. | [Apel și trecere în fundal](test/chat_visibility_test.dart) |
| Ridicată | Numele unui contact sau date dintr-un pachet necunoscut puteau apărea în jurnale. Evenimentele ajungeau automat și în consola de sistem. | Se limitează datele păstrate și se filtrează câmpurile provenite de la alte dispozitive. Se maschează adresele Bluetooth în jurnalul Android. Exportul USB rămâne manual. | [Jurnal Dart](test/state_test.dart), [date de contact](test/core_msgs_test.dart), [jurnal Android](android/app/src/test/java/io/github/nahida4479/ripplo/platform/DiagTest.kt) |
| Medie | Un jurnal comprimat se putea extinde complet în memorie înainte de verificarea dimensiunii. | Aplicația verifică limita de 45 000 de caractere pentru conținutul comprimat în Base64 și oprește decodarea când rezultatul depășește 400 000 de unități UTF-16. | [Limite, inclusiv caractere românești](test/core_msgs_test.dart) |
| Medie | Dacă se pierdeau confirmarea SimpleX și prima cerere de reverificare, expeditorul putea continua să aștepte. | Aplicația repetă doar cererea de confirmare a salvării. Aceasta poate fi rezolvată cu chatul destinatarului închis. | [Pierderea răspunsului și a cererii](test/simplex_test.dart) |
| Medie | O invitație livrată printr-o rută SMP mai lentă decât anularea ei putea porni soneria după încheierea apelului. | Aplicația reține și anularea care precede invitația, verificând perechea contact și identificator de apel. | [Ordinea inversată și apelul următor](test/internet_calls_test.dart) |
| Medie | O ofertă de document sau fotografie putea declanșa o alertă într-o conversație pe silențios. | Ofertele fără text respectă setările pentru silențios și mențiuni. Modul obișnuit păstrează alertele. | [Cele trei moduri de notificare](test/transfer_restart_test.dart) |

## Limitele remedierilor

- Am simulat eșecul scrierii inițiale într-un depozit de test, am redeschis conversația și am verificat o singură livrare după reîncercare. Curățarea datelor parțiale depinde de accesul la stocare. Un disc complet defect sau închiderea forțată a aplicației poate împiedica inclusiv salvarea schiței. Dacă ai început între timp alt text, acesta are prioritate.
- Pentru un text eligibil, prima verificare SimpleX pornește după cel puțin 8 secunde. Următoarele două așteaptă încă 16 și respectiv 32 de secunde. Momentul depinde de rută și de programarea Android. Se urmăresc cel mult 512 perechi mesaj–destinatar în memorie, cu cel mult patru cereri simultane. După repornire, contorul se poate relua. Confirmarea necesită răspunsul dispozitivului care a salvat mesajul.
- Anulările de apel se rețin local în memorie, cu cel mult 128 de intrări și eliminarea celor mai vechi de două minute la următoarea actualizare. Repornirea procesului șterge această listă.
- O înregistrare întreruptă este anulată și nu se păstrează ca schiță. La finalizarea normală se verifică dimensiunea fișierului înainte de încărcarea în memorie. Pentru testele de întrerupere am folosit un înregistrator simulat.
- Jurnalele tehnice pot conține ore, identificatori prescurtați și detalii de transport. Revizuiește-le înainte de a le exporta. Înregistrările deja exportate în versiunile precedente nu sunt modificate.

## Verificări automate

- Analiza statică Dart a trecut pentru aplicație, teste și instrumentele SimpleX și de previzualizare verificate.
- Au trecut **1043 teste Flutter** și **252 de teste JVM**. Rulările separate, inclusiv cele pentru regresii, nu sunt adăugate la aceste totaluri. Testul de traduceri a fost actualizat pentru avertizarea nouă în română și engleză.
- Suita include mesaje, grupuri, stocare, transferuri și reluare, SimpleX, semnalizare WebRTC, schimbarea rețelei, SMS/MMS, Meshtastic, blocarea aplicației, traduceri, interfață și actualizare. Testele folosesc evenimente și dispozitive simulate acolo unde au nevoie de hardware.
- În manifest, backupul Android este dezactivat. Procesul media rămâne privat. Receptoarele SMS și MMS exportate cer permisiunile de sistem corespunzătoare. Nu s-au adăugat permisiuni sau dependențe. În fișierele DEX verificate nu au fost găsite referințe la pachetele Google Play Services, Google Play sau Firebase căutate.

## Pachetul verificat

APK de test pentru `org.meshchat.messenger`, versiunea 0.66.73, cod 6673, SDK minim 31 și SDK țintă 36. Am recompilat codul Flutter și Android al aplicației și am reutilizat resursele și bibliotecile terțe din APK-ul 0.66.72. La comparația fișierelor din arhivă s-au schimbat manifestul, `classes6.dex`, `libapp.so` și fișierele de semnare. Am verificat semnătura cu Android apksigner, arhitectura ARM64 și alinierea bibliotecilor native pentru pagini de 16 KiB.

- Certificat de test SHA-256 `9fec8def5509917e6a1abb0a018e56691df9f3e034ae832ffd2204306fb532d6`
- APK SHA-256 `a4929b1834d0271cc2b1aba5dd931f1b1a048615874a0ed69fbc862a0209d9ca`

## Ce necesită validare în teren

Nu am instalat această versiune pe un dispozitiv fizic. Rămân de verificat instalarea peste 0.66.72 cu date reale, vocea și camera pe telefon și tabletă, trecerea între Wi-Fi și rețelele operatorilor, livrarea în repaus Android, transferul real al unui fișier de 2 GB, SMS/MMS cu SIM și comunicația cu stații Meshtastic. Auditul nu certifică securitatea criptografică și nu măsoară FPS, latența, bateria sau fiabilitatea releelor publice.
