# Messenger 0.66.35 · Apeluri pe conexiuni mobile instabile

[APK Android de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.35/Messenger-v0.66.35.apk) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.35/SHA256SUMS-0.66.35.txt) · [Cod sursă](https://github.com/lwxifer10000/Messenger-/tree/v0.66.35)

În timpul unui apel prin internet, apasă pe rândul cu durata și conexiunea pentru a vedea detaliile audio. **Dus-întors** arată timpul în milisecunde de care are nevoie un mesaj criptat ca să ajungă prin releu la celălalt telefon și să primească răspuns. O valoare mai mare înseamnă o întârziere mai mare. Cifra include procesarea pe telefoane. Nu măsoară viteza de descărcare.

<img src="https://raw.githubusercontent.com/lwxifer10000/Messenger-/v0.66.35/docs/latency-0.66.35.png" width="285" alt="Detaliile unui apel de test prin date mobile, cu întârzierea dus-întors și modul Economic">

Captură din interfața în română, cu date simulate și imagini de test. Valoarea afișată este un exemplu.

## Voce și imagine

Messenger verifică întârzierea aproximativ la fiecare 5 secunde cât timp trimite audio sau video prin internet. Măsurătorile expiră după 12 secunde și se resetează la schimbarea rețelei. Alegerea modului Economic sau Automat se face în continuare din butonul din dreapta sus.

| Întârziere dus-întors | Ținta pentru vocea transmisă | Imagine transmisă în modul Automat |
| --- | --- | --- |
| Sub 180 ms | 24 kbps | Până la 640 × 480 |
| 180–349 ms | 24 kbps | Până la 640 × 480, cu un ritm mai redus pentru cadrele mari |
| 350–699 ms | 20 kbps | Până la 320 × 240 |
| De la 700 ms | 16 kbps | Până la 320 × 240, cu mai mult timp între cadre |

În modul Economic, rezoluția prin releu rămâne limitată la 320 × 240. Când legătura se îmbunătățește, Messenger așteaptă trei evaluări favorabile consecutive înainte să crească din nou calitatea. Dacă pierderile sunt mari sau conexiunea se întrerupe, aplicația poate reduce vocea la 12 kbps și poate opri camera. O cameră oprită se repornește manual. Pe Wi-Fi local, limita rămâne 720p.

La pierderea izolată a unui pachet de voce prin internet, codecul Opus poate genera până la 60 ms de sunet estimat pentru a atenua întreruperea. Aplicația verifică mai întâi autenticitatea pachetului următor și spațiul disponibil pentru redare. Această estimare nu recuperează cuvintele pierdute.

## Revenire din fundal și trafic în repaus

- Când revii în Messenger, Android verifică din nou rețeaua implicită. După cel puțin 15 secunde în fundal, aplicația verifică și conexiunea cu releul sau grăbește o reîncercare în așteptare. Modul **Doar LoRa** continuă să blocheze releele.
- Verificările de prezență la 55 de secunde pot menține și sesiunea MQTT. Aplicația evită pingurile separate când are trafic recent și trimite deja o verificare de prezență. Dacă nu primește răspuns la un ping urgent în 4 secunde, închide conexiunea blocată și încearcă reconectarea.
- În fundal, pentru un contact indisponibil, intervalul dintre încercări crește până la 220 de secunde. Un contact care revine poate iniția imediat schimbul de mesaje de conectare. Contactele online păstrează intervalul obișnuit de 55 de secunde.

Setările se păstrează la actualizare. Pentru prima configurare, vezi [apelurile prin releu](https://github.com/lwxifer10000/Messenger-/blob/v0.66.33/VERSIUNE-0.66.33.md) și [notificările Android](https://github.com/lwxifer10000/Messenger-/blob/v0.66.34/VERSIUNE-0.66.34.md). Ambele telefoane trebuie să activeze apelurile prin internet și să aibă acces la același releu MQTT cu TLS. Android poate suspenda aplicația sau rețeaua. Primirea apelurilor când aplicația este oprită forțat nu este disponibilă.

## Verificări

Au trecut 871 de teste Flutter și 187 de teste JVM. Analiza Dart nu a găsit probleme.

În 440 de secunde simulate în fundal, pentru un contact indisponibil, aplicația a trimis 3 verificări periodice de prezență în loc de 8, excluzând încercarea inițială și pingurile comune ale releului. Acesta este un număr de verificări, nu un procent de economisire a bateriei.

Testele includ Opus cu sunet sintetic, simulări ale întârzierii și ale pierderii de pachete, revenirea unui contact, reconectarea și două instanțe conectate la Mosquitto prin TLS local, cu identități Signal simulate. Pentru a repeta testele de transport, folosește Flutter, OpenSSL și Mosquitto și rulează `bash tool/test_internet_relay.sh` după instalarea dependențelor.

Pe două telefoane fizice rămân de măsurat consumul bateriei și al datelor, calitatea percepută a sunetului, fluiditatea imaginii și comportamentul rețelelor 4G și 5G cu ecranul blocat.

## Instalare

APK-ul Android are codul 6635 și aceeași cheie de test ca 0.66.34. Fă o copie de siguranță înainte de actualizare. Dezinstalarea șterge datele locale.

Actualizarea nu adaugă permisiuni sau servicii Google. Codul Kotlin, Java și Flutter este recompilat. Pachetul păstrează resurse și biblioteci precompilate din Ripplo 0.64.0. Compilarea integrală prin Gradle rămâne de verificat. Vezi [metoda de compilare](https://github.com/lwxifer10000/Messenger-/blob/v0.66.35/VERSIUNE-0.64.5.md).
