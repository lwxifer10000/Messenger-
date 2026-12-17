# Messenger 0.66.62 pentru Android ARM64

Versiune de test pentru telefoane și tablete cu Android 12 sau mai nou. Codul Android este 6662.

[Descarcă APK-ul ARM64](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.62/Messenger-v0.66.62-arm64-v8a.apk) · [Verifică SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.62/SHA256SUMS-0.66.62.txt)

## Instalare și asociere

1. Salvează o copie criptată a conversațiilor. Actualizează ambele dispozitive peste versiunea anterioară, fără să dezinstalezi aplicația. Pachetul folosește aceeași cheie de test ca 0.66.61.
2. Deschide profilul contactului și verifică **Relee SimpleX**. Pentru o asociere nouă, conectează întâi telefoanele local, de exemplu la aceeași rețea Wi-Fi cu acces la internet. Activează opțiunea pe ambele dispozitive și așteaptă confirmarea asocierii.
3. Dacă vrei și apeluri prin internet, activează **Apeluri prin SimpleX** pentru acel contact pe ambele dispozitive. Pentru test, lasă un telefon pe Wi-Fi și treci cu celălalt pe date mobile.

Asocierile SimpleX și selecția contactelor se păstrează la actualizare. Messenger șterge adresele brokerilor MQTT din configurația aplicației. Un contact care folosea exclusiv MQTT are nevoie de asocierea SimpleX pentru comunicare prin internet. Nu există o asociere automată bazată pe adresa unui broker vechi.

## Mesaje

Messenger încearcă mai întâi legăturile locale compatibile, inclusiv Wi-Fi, Bluetooth și LoRa. SimpleX este singura opțiune de releu prin internet pentru mesajele Messenger. Aplicația poate folosi alte rute SimpleX deja asociate dacă o rută eșuează. Un mesaj rămâne în coada locală până la confirmarea primirii. Dacă ruta nu este disponibilă, lasă mesajul în coadă pentru reîncercare.

Setările SMS și MMS rămân separate. Stația Meshtastic poate avea propriul acces MQTT. Messenger ignoră pachetele marcate ca sosite pe această cale și păstrează avertismentul și opțiunea de oprire a transmisiei stației. Actualizarea nu schimbă automat configurația radioului.

## Apeluri

SimpleX transmite invitația criptată și datele pentru stabilirea apelului prin internet. RingRTC gestionează apelul video cu profil HD 720p la maximum 30 FPS. În modul direct, descoperirea adresei publice folosește STUN Cloudflare și interlocutorul îți poate vedea adresa IP. Dacă rețeaua blochează legătura directă, poți configura un server TURN propriu. Releele SimpleX nu transportă fluxul audio-video.

Între două telefoane actualizate, un apel local poate rămâne audio fără să pornească motorul video. Oricare dintre participanți poate solicita video. Camera se activează separat pe fiecare dispozitiv. Pe Wi-Fi Aware, Messenger acceptă și adrese IPv6 locale compatibile. Dacă video nu se poate conecta, încearcă un apel nou cu ambele telefoane în aceeași rețea Wi-Fi, fără izolarea clienților.

Procesul separat pentru RingRTC permite revenirea la sunet când procesul video se oprește. Închiderea raportată pe Pixel 10a nu a putut fi reprodusă pe un dispozitiv fizic. [Detalii despre verificări](AUDIT-0.66.62.md)
