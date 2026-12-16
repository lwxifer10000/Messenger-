# Messenger 0.65.9 · Fișiere și reluarea transferurilor

[APK Android de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.65.9/Messenger-v0.65.9.apk) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.65.9/SHA256SUMS-0.65.9.txt) · [Cod sursă](https://github.com/lwxifer10000/Messenger-/tree/v0.65.9)

Poți trimite un traseu GPX, un PDF sau alt fișier local de cel mult **20 MiB** (20.971.520 de octeți) într-o conversație Messenger sau într-un grup. Actualizează ambele telefoane la 0.65.9. Într-un grup, fiecare destinatar are nevoie de o versiune compatibilă.

<img src="test/goldens/messenger-documents-dark.png" width="320" alt="Traseu GPX primit și hartă PDF trimisă, conversație simulată în română">

## Cum trimiți și salvezi un fișier

1. Deschide conversația, apasă **+** și alege **Alege un fișier · max. 20 MiB**. Dacă atașamentele sunt blocate pentru un contact nou, începeți printr-un schimb de mesaje text.
2. Selectează un fișier local în Android. Verifică numele și dimensiunea, adaugă opțional o descriere și apasă butonul de trimitere. Poți pregăti câte un document odată.
3. Pentru a exporta un fișier din conversație, apasă **Salvează o copie** și alege destinația în Android. Aplicația nu deschide automat documentul. Copia din afara aplicației rămâne la destinația aleasă chiar dacă ștergi mesajul. Deschide numai fișiere din surse în care ai încredere.

## Ce se întâmplă dacă pierzi legătura

- Expeditorul păstrează în baza de date criptată fișierul și, temporar, datele necesare reluării. Lasă spațiu liber pentru ambele. Documentele din istoric se citesc la cerere.
- La reîncercare, cele două aplicații verifică prin mesaje criptate ce fragmente de 32 KiB sunt deja disponibile. Dacă evidența este intactă, se trimit doar fragmentele lipsă. Apare numărul fragmentelor reutilizate. Destinatarul poate păstra fragmente incomplete până la 24 de ore de la începutul recepției, cu o limită comună de 100 MiB. După expirare sau dacă evidența este inconsistentă, transferul poate reîncepe integral.
- Pentru documente, **Livrat** cere confirmarea aplicației destinatare după verificarea integrității și salvarea mesajului. Dacă se pierde confirmarea, o nouă verificare poate încheia livrarea fără să retrimită fișierul. Confirmarea nu indică dacă destinatarul a deschis documentul.
- În grup, fiecare membru are propria confirmare. Dacă un membru rămâne offline, ceilalți pot primi documentul. [Coada de trimitere](VERSIUNE-0.65.7.md) permite pauza și reîncercarea. Revenirea unei conexiuni directe permite reluarea automată cât timp Messenger rulează.
- Un telefon mai vechi care nu răspunde la verificare lasă documentul în așteptare. Fotografiile, videoclipurile și mesajele vocale pot reutiliza fragmente cu un partener compatibil. Aceste tipuri media păstrează și posibilitatea de retrimitere integrală cu versiunile anterioare.

## Limite și instalare

Folosește legătura Messenger prin Wi-Fi sau Bluetooth între telefoane. Pentru fișiere mari este preferabil Wi-Fi. Conexiunea Bluetooth dintre telefon și stația Meshtastic nu mărește capacitatea LoRa. Documentele nu se transmit prin LoRa sau SMS. [Fotografiile prin Meshtastic](VERSIUNE-0.65.5.md) au propriile reguli. Versiunea nu adaugă un server de stocare sau un serviciu Google.

Fă o copie de siguranță înainte de actualizare. Codul Android este 6509. APK-ul folosește aceeași cheie de test ca 0.65.8. Codul Kotlin, Java și Flutter este recompilat. Pachetul păstrează unele resurse și biblioteci precompilate din Ripplo 0.64.0. Compilarea integrală prin Gradle, selectorul de fișiere și transferul pe telefoane fizice rămân de verificat. [Detalii despre compilare](VERSIUNE-0.64.5.md)

## Cum poți verifica reluarea

În testul simulat cu nouă fragmente, conexiunea a căzut după primele două. După reîncărcarea cozii, expeditorul a transmis cele șapte fragmente lipsă. Fișierul primit a fost identic cu originalul. Pentru o probă pe telefoane, trimite un PDF de câțiva MiB și întrerupe legătura în timpul transferului. Reconectează telefoanele, verifică numărul de fragmente păstrate și compară copia salvată cu fișierul inițial.
