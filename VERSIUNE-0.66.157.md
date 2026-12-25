# Messenger 0.66.157

Android ARM64 · 6757 · Test

- Recepția în fundal reîncearcă deschiderea mesajelor după erori repetate și procesează în ordine loturi de pachete de mesaje și control al transferurilor când există un consumator activ și cheia locală este disponibilă.
- O notificare eșuată poate fi reluată la procesarea mesajului. Deblocarea poate grăbi recuperarea serviciului după erori temporare.
- Apelurile de grup confirmă separat recepția cadrelor video pe ruta locală. Dacă lipsesc confirmările, aplicația poate transmite și prin conexiunea WebRTC autorizată. Verificările rutei de rezervă sunt mai rare când legătura locală funcționează.
- Apelurile individuale detectează întârzierea primului cadru când camera interlocutorului este activă. Statisticile video identice nu mai declanșează actualizări repetate.
- Partajarea live reduce frecvența solicitărilor GPS și a transmisiilor când telefonul staționează.

## Limite

Instalați versiunea nouă pe ambele telefoane pentru confirmările video. Un participant cu versiune veche poate determina trafic suplimentar pe ruta de rezervă autorizată. WebRTC poate expune IP-ul participanților. Schimbarea rețelei poate produce pauze. Android poate întârzia recepția în Doze și actualizările GPS. Oprirea forțată a aplicației întrerupe partajarea. Continuitatea pe rețele mobile reale și economia de energie trebuie măsurate pe telefoane.
