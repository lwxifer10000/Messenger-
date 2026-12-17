# Messenger 0.66.73 pentru Android 12+ ARM64

[Descarcă APK-ul de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.73/Messenger-v0.66.73-arm64-v8a.apk) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.73/SHA256SUMS-0.66.73.txt) · [Verificări tehnice](AUDIT-0.66.73.md)

Versiune de test pentru telefoane și tablete Android 12 sau mai noi, cu procesor ARM64. Pachetul păstrează identificatorul și cheia de semnare din 0.66.72. Instalează peste versiunea anterioară, fără să dezinstalezi Messenger. Este recomandată o copie de siguranță criptată înainte de instalare.

## Cum actualizezi

1. Deschide **Setări → Actualizări → Verifică acum**.
2. Apasă **Actualizează** sau **Instalează**. Dacă Android cere permisiunea de a instala aplicații din această sursă, acord-o aplicației Messenger și revino.
3. Confirmă instalarea în Android. În setări ar trebui să apară versiunea **0.66.73**.

## Ce se schimbă în conversații

- Dacă salvarea inițială a textului sau fotografiei eșuează, Messenger retrage mesajul din coadă și din istoric. Când chatul rămâne deschis, verifică ce a rămas în câmpul de scriere înainte să reîncerci. Dacă ai început alt text între timp, acesta are prioritate.
- Pentru un text trimis prin SimpleX, aplicația poate cere din nou confirmarea salvării când răspunsul se pierde. Reverificarea transmite identificatorul mesajului. A doua bifă depinde de răspunsul telefonului destinatarului.
- Chatul acoperit de apel păstrează mesajele necitite. O conversație pe silențios sau cu alerte doar la mențiuni nu mai semnalează ofertele de fotografii și documente fără text.
- O invitație de apel întârziată, deja anulată, este ignorată cât timp Messenger păstrează anularea.
- O înregistrare vocală în curs se anulează la pornirea unui apel, la blocarea Messenger sau când aplicația devine ascunsă. Mesajul vocal întrerupt nu este trimis și nu se păstrează ca schiță.
- Jurnalele de diagnosticare sunt mai restrânse. Verifică informațiile tehnice înainte de a folosi exportul manual.

## Verificare pe două dispozitive

Recomandăm actualizarea ambelor dispozitive. Pentru test, folosește un cont de test și mesaje fără informații personale.

1. Cu un telefon pe date mobile și celălalt pe Wi-Fi, trimite un mesaj prin SimpleX și lasă chatul destinatarului închis. Verifică apariția confirmării de livrare înainte de deschidere.
2. Deschide conversația, pornește un apel și primește un text. Confirmarea citirii trebuie să aștepte revenirea în chat.
3. Începe o înregistrare vocală și primește un apel. Verifică microfonul în ambele sensuri și asigură-te că mesajul vocal întrerupt nu a plecat.
4. Pune conversația pe silențios și trimite către ea un document și o fotografie. Verifică separat că un alt chat cu alerte active notifică în continuare.

[Raportul de audit și limitele verificărilor](AUDIT-0.66.73.md)
