# Messenger 0.64.3 pentru Android

Versiune de test, cod 6403. Se poate instala peste 0.64.2 cu aceeași semnătură de test. Păstrează o copie de siguranță a conversațiilor înainte de instalare.

## Meshtastic

În **Setări → LoRa**, conectează stația prin Bluetooth sau Wi-Fi. Apasă **Noduri Meshtastic** sau numele stației conectate. Panoul oferă următoarele informații și acțiuni.

- Identificatorul fiecărui nod cunoscut de stație, în formatul Meshtastic `!1234abcd`. Atinge-l pentru a-l copia.
- Data și ora locală a ultimei recepții, începând cu cele mai recente. Marcajele temporale lipsă, din viitor sau anterioare anului 2020 apar ca „Oră necunoscută”.
- Filtrare după identificator și după recepțiile din ultimele două ore. Un nod poate să nu mai fie accesibil în prezent. Lista este o evidență radio locală. Nu confirmă identitatea unui contact și nu reprezintă o poziție GPS.
- Numărul de pachete trimise și primite prin LoRa. Butonul de reîmprospătare citește din nou starea locală. Căutarea și filtrarea nu trimit interogări în rețeaua radio.
- Limita de salturi raportată de stație, dacă este disponibilă, separat de cele cinci salturi solicitate pentru pachetele Messenger. Numărul efectiv de retransmisii depinde de rețea.

## Setările stației

În varianta Android precedentă, codul preluat din Ripplo putea cere la conectare o sesiune de administrare pentru a schimba limita de salturi, a activa emisia și a activa amplificarea la recepție. În 0.64.3 am eliminat această operație automată. Actualizarea nu poate reconstitui setările anterioare. Dacă ai utilizat o versiune mai veche, verifică valorile în aplicația Meshtastic. Dacă emisia este dezactivată, Messenger respectă această alegere.

## Verificări și limite

Toate cele 512 teste Flutter au trecut. Analiza statică Dart pentru lib și test nu a raportat probleme.

Am verificat aplicația Flutter cu date radio simulate și am comparat interfața cu o captură de referință. Datele de probă din imagine nu apar în aplicația instalată. Nu am avut acces la un telefon și o stație fizică pentru a confirma funcționarea prin Bluetooth și TCP. Această versiune nu adaugă USB, RSSI/SNR, bateria stației sau compatibilitate cu mesajele text ale clientului oficial Meshtastic.

APK-ul folosește aceeași bază nativă ca 0.64.2. Pentru această versiune, modificările din LoraSession.kt și LoraTransport.kt au fost aplicate și în codul Smali folosit la asamblarea APK-ului de test. Am verificat semnăturile v2 și v3 și am inspectat fișierele DEX din APK-ul final. Verificarea statică a rutinei radio poate fi repetată cu următoarele comenzi.

```sh
apktool d -r Messenger-0.64.3.apk -o inspect-radio
python3 tool/check_radio_release.py inspect-radio
```

[Funcțiile și limitele versiunii anterioare](VERSIUNE-0.64.2.md) rămân valabile în afara modificărilor descrise aici. Proiectul rămâne în dezvoltare.
