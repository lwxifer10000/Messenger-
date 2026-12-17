# Messenger 0.66.76 pentru Android 12+ ARM64

[Descarcă APK-ul de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.76/Messenger-v0.66.76-arm64-v8a.apk) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.76/SHA256SUMS-0.66.76.txt) · [Verificări tehnice](AUDIT-0.66.76.md)

Versiune de test pentru telefoane și tablete Android 12 sau mai noi, cu procesor ARM64. Pachetul păstrează identificatorul și cheia de semnare din 0.66.75. Instalează peste versiunea anterioară, fără să dezinstalezi Messenger. Este recomandată o copie de siguranță criptată înainte de instalare.

## Messenger fără SMS, MMS, agendă sau apeluri prin SIM

**Înainte de actualizare**, dacă Messenger este aplicația SMS implicită, alege altă aplicație în **Setările Android → Aplicații → Aplicații prestabilite → Aplicație SMS**. Copiază întâi în loc sigur ciornele sau atașamentele MMS pe care le ai doar în vechea interfață. Denumirile meniurilor pot diferi între telefoane.

Messenger 0.66.76 elimină accesul la agenda Android, asocierea numerelor cu profilurile, trimiterea și primirea SMS/MMS și opțiunile de apel prin SIM. Apelurile audio și video rămân în Messenger. Poți folosi în continuare datele mobile, Wi-Fi, Bluetooth, Meshtastic și SimpleX XFTP pentru funcțiile compatibile.

## Cum actualizezi

1. Deschide **Setări → Actualizări → Verifică acum**.
2. Apasă **Actualizează** sau **Instalează**. Dacă Android cere permisiunea de a instala aplicații din această sursă, acord-o aplicației Messenger și revino.
3. Confirmă instalarea în Android. În setări ar trebui să apară versiunea **0.66.76**.

## Ce se întâmplă cu datele existente

- Prima deschidere a profilului elimină numerele asociate anterior contactelor și opțiunea de trimitere automată prin SMS. Același proces rulează la deschiderea unui profil restaurat. Identitățile și verificările Messenger se păstrează.
- Aplicația nu modifică agenda sau istoricul de mesaje al Android. Conversațiile din sistem se citesc în aplicația aleasă pentru SMS. Datele private din vechiul modul, precum ciornele și arhiva locală MMS, nu sunt exportate sau șterse automat. Noua versiune nu mai are interfață pentru acestea.
- Numerele deja scrise în mesaje rămân text. Copiile istorice ale textelor expediate prin operator din chat sunt marcate separat. Messenger nu le retrimite și nu cere retragerea lor.
- Meniul **+** oferă Galerie, Fișier și Locație. Apelurile pierdute sau fără legătură afișează opțiuni pentru rețelele Messenger. Contactele se adaugă prin metodele Messenger, de exemplu prin QR.

[Interfața în tema închisă](test/goldens/messenger-panel70-dark.png) · [Tema deschisă](test/goldens/messenger-panel70-light.png)

[Rezultate și limite](AUDIT-0.66.76.md)
