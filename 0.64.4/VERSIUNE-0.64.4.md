# Messenger 0.64.4 pentru Android

Versiune de test, cod Android 6404, pachet `org.meshchat.messenger`.

## Instalare peste o versiune anterioară

1. Creează o copie criptată a conversațiilor și păstrează separat codul de recuperare.
2. Descarcă [Messenger-v0.64.4.apk](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.64.4/Messenger-v0.64.4.apk) și compară suma SHA-256 cu cea din [pagina versiunii](https://github.com/lwxifer10000/Messenger-/releases/tag/v0.64.4).
3. Deschide fișierul pe telefon și alege actualizarea aplicației existente. Dacă Android semnalează o semnătură incompatibilă, păstrează instalarea existentă și verifică proveniența pachetului. Dezinstalarea poate șterge istoricul local.

Versiunile 0.64.0–0.64.3 caută actualizări la proiectul de origine. Trecerea la 0.64.4 se face manual. La instalare, Android extrage bibliotecile potrivite pentru telefon. Lasă spațiu liber suplimentar.

## Mesaje și Meshtastic

- După restaurarea unei copii, mesajele aflate în coada de expediere necesită retrimitere manuală. Redeschiderea conversației și reapariția contactului nu autorizează trimiterea. La o repornire obișnuită, coada locală rămâne activă.
- Ștergerea în timpul criptării oprește expedierea încă neinițiată. Un pachet deja transmis poate ajunge la destinatar.
- În grupuri, aplicația salvează confirmările intermediare ca să reducă retransmiterea către membrii care au primit deja mesajul.
- Când Messenger primește o confirmare de transport prin LoRa pentru un contact cu schimb de identitate confirmat, încearcă să retrimită cel mai vechi mesaj text eligibil către acel contact. Limita este o încercare la 15 secunde pentru fiecare contact. Nu trimite automat fotografii, miniaturi, avatarul sau alte atașamente la acest eveniment. Un mesaj text poate conține coordonate deja trimise de utilizator.
- Detectarea unei stații singure nu confirmă disponibilitatea contactului. Confirmarea de transport nu dovedește citirea mesajului. Comunicarea folosește protocolul Messenger între clienți compatibili.
- Dacă ai folosit 0.64.0–0.64.2, verifică setările stației conform [ghidului 0.64.3](VERSIUNE-0.64.3.md). Actualizarea păstrează setările curente.

## Actualizări și integritate

Messenger verifică [versiunile proprii](https://github.com/lwxifer10000/Messenger-/releases). Cu actualizările automate dezactivate, poți folosi verificarea manuală din Setări. În aplicație, versiunile de test pot primi oferte de test când versiunea instalată este marcată ca atare între ultimele 30 de publicări. Serviciul Android în fundal verifică versiunile stabile pentru pachetul obișnuit.

Publică fișierul `Messenger-vX.Y.Z.apk` ca atașament GitHub sau indică în notele versiunii un link Markdown către `https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/X.Y.Z/Messenger-vX.Y.Z.apk`. Include pe o linie separată suma SHA-256 în hexazecimal, două spații și numele fișierului. Pentru atașamente, valoarea SHA-256 furnizată de GitHub are prioritate. Android verifică suma, numele pachetului și semnătura înainte de instalare. Când lipsește o sumă de referință, integritatea rămâne neverificată.

## Limite și verificări pe dispozitive

APK-ul este semnat cu cheia de test a versiunii 0.64.3. Combină Flutter recompilat și modificări native cu elemente din APK-ul Ripplo 0.64.0, conform [descrierii compilării](README.md#apk-de-test). Compilarea integrală Android din surse, instalarea pe telefoane și probele cu stații fizice rămân de făcut.

Pentru testare, verifică pe două telefoane păstrarea istoricului după actualizare, livrarea după repornire fără redeschiderea chatului și lipsa retransmiterilor după restaurare. Cu două stații Meshtastic, verifică apoi reluarea unui singur text la o confirmare LoRa și păstrarea configurației fiecărei stații.
