# Messenger 0.66.212 · audit de implementare

Baza este Stable 0.66.211. Evaluarea acoperă codul, configurația Android și testele automate. Nu certifică protocoalele criptografice și nu substituie testarea pe telefoane.

## Monitorul conversației

În captura de pe 4G+, Tor era pregătit și exista un mesaj în așteptare. Starea generică SimpleX nu identifica etapa lipsă. Indicatorul PQXDH privește dovezile sesiunii și nu demonstrează o eroare de transport. Noua prezentare face distincția între contact neverificat pentru rutare, asociere în curs, lipsa rutei comune, suspendare, limită de coadă și abonament neconfirmat. Un abonament local nu dovedește primirea pe telefonul celălalt.

Dacă lipsește ruta, deschide Diagnosticare conexiuni în conversație. Repararea poate reîmprospăta lista vecinilor autorizați. Dacă telefoanele nu au o cale comună, schimbul unei invitații private prin Adaugă contact rămâne necesar. Verifică păstrarea identității și a istoricului înainte și după asociere.

## Securitate și date

- Am urmărit politica Tor obligatorie din app_state.dart, condițiile de disponibilitate din messenger_mobile.dart și separarea permisiunii de apel direct. Nu am relaxat verificarea identității sau mecanismele de criptare.
- Manifestul principal dezactivează backupul Android. Activitatea de intrare și serviciul protejat de BIND_JOB_SERVICE sunt exportate. Nu s-au adăugat permisiuni. Testul multimedia folosește doar permisiuni deja acordate și cere aplicația în prim-plan.
- Exporturile de diagnostic filtrau incomplet URI-urile de fișiere și invitații, adresele de e-mail și unele credențiale. Se aplică filtrarea inclusiv la copierea rapoartelor de apel și livrare. Verifică manual orice jurnal liber înainte de distribuire.
- Verificarea separată a arhivei folosește autentificarea Android, citirea integrală prin BackupFormat, verificarea identității, profilului și setărilor în BackupEngine.stage, apoi discard. Nu generează un token de activare. Restaurarea reverifică arhiva. Un rezultat pozitiv nu garantează recuperarea fiecărui atașament extern.

## Interfață și resurse

- Lățimea etichetelor de stare este limitată pentru texte lungi. Etichetele de rețea folosesc un rând suplimentar sub 360 de pixeli logici. Testele noi acoperă româna și engleza la 320 de pixeli logici și scalare 140%. Comparațiile vizuale existente sunt păstrate.
- Setări → Securitate și confidențialitate → Monitor de securitate → Test de conexiune și trafic. Datele Android sunt estimări pe 24 de ore pentru UID-ul aplicației și pot întârzia. Testul nu verifică telefonul destinatar. Testul multimedia deschide o cameră fără captură, caută semnal audio și pornește un ton pe ieșirea curentă. Verifică audibilitatea separat.
- Nu au fost găsite dependențe directe fără referințe în lib. Nu s-au eliminat migrările, protocoalele dezactivate sau modulele necesare restaurării. Nu se presupune o reducere a APK-ului sau a memoriei fără măsurători.

## Verificări fizice rămase

Pe două dispozitive, verifică sesiuni noi și existente, Wi-Fi și operatori mobili diferiți, apel audio/video direct și rezervă Tor, ecran blocat, schimbarea rețelei și repornirea. Compară traficul cu Android, verifică redarea pe difuzor și căști, refuzul permisiunilor, fișiere trunchiate, o copie validă și lipsa modificărilor după verificare. Măsoară memoria și bateria pe 24 de ore.
