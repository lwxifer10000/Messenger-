# Messenger 0.66.36 pentru Android

[APK Android de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.36/Messenger-v0.66.36.apk) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.36/SHA256SUMS-0.66.36.txt) · [Cod sursă](https://github.com/lwxifer10000/Messenger-/tree/v0.66.36)

## Video HD prin internet

1. Instalați versiunea de test pe ambele telefoane. În conversație, apăsați pe numele contactului și apoi pe **Configurează releele**.
2. Configurați un releu MQTT privat comun, cu TLS și activați **Apeluri prin internet** la ambele capete. Releul trebuie să accepte traficul video. Nu folosiți un serviciu public care interzice acest tip de trafic.
3. Porniți apelul și activați camera. La trecerea pe internet, Messenger selectează **Economic** pentru a limita consumul de date.
4. Apasă pe **Economic** în colțul de sus al imaginii pentru a trece pe **Automat**. Fiecare persoană alege calitatea imaginii pe care o trimite. Apasă din nou pentru a reveni la Economic.

<img src="https://raw.githubusercontent.com/lwxifer10000/Messenger-/v0.66.36/docs/hd-0.66.36.png" width="285" alt="Apel simulat pe date mobile, cu indicatorul Automat · HD 720p">

*Captură din interfața în limba română, cu o imagine de test și statistici simulate.*

În modul Automat, imaginea poate ajunge la **1280 × 720, cu cel mult 10 cadre pe secundă** prin releu. Ambele aplicații trebuie să accepte HD, iar camera trebuie să poată furniza această rezoluție. Indicatorul **HD 720p** apare la decodarea imaginii locale de această dimensiune.

Messenger trimite verificări criptate după cadre video, la intervale de aproximativ două secunde. Pentru HD sunt necesare trei răspunsuri consecutive în cel mult 120 ms fiecare și câteva secunde de stabilitate. Timpul dus-întors este un indiciu despre conexiune, nu o măsurare a vitezei de transfer. O întârziere mai mare, lipsa unui răspuns recent, o coadă de transmisie ocupată sau schimbarea rețelei reduc calitatea disponibilă. Dacă transmisia video se oprește, repornește manual camera când conexiunea își revine.

Conexiunea TLS trimite acum pe rând vocea, imaginea, mesajele și verificările de rețea. Astfel, o verificare pornită în timpul trimiterii unui cadru nu mai închide conexiunea. Aplicația limitează numărul de cadre în așteptare și acordă prioritate vocii. Meshtastic și LoRa rămân în afara traseului apelurilor.

## Voce cu ecranul blocat

Ține Messenger deschis până se conectează apelul și permite accesul la microfon. Cu notificările activate, vei vedea **Apel în desfășurare**, fără numele contactului. Poți reveni la apel sau îl poți închide din notificare. O comandă de închidere dintr-un apel anterior nu poate opri un apel nou.

La blocarea ecranului sau trecerea în fundal, camera se oprește. O poți reporni manual după revenire. Android folosește un serviciu în prim-plan pentru a ajuta conversația audio să continue și poate menține procesorul activ pe durata apelului. Aceasta poate crește consumul bateriei. Serviciul nu pornește singur microfonul și nu repornește apelul după închiderea aplicației. Android poate restricționa pornirea serviciului dacă aplicația este deja în fundal. Primirea apelurilor când aplicația este suspendată nu este garantată.

Pe Android, pragul inițial de redare a vocii scade de la 100 la 60 ms de sunet acumulat. După golirea rezervei, pragul revine la 100 ms. Limita cozii audio scade de la 400 la 240 ms. Aceste valori descriu redarea locală. Întârzierea totală depinde și de microfon, rețea, codec și dispozitivul de redare.

## Verificări

Au trecut 875 de teste Flutter și 191 de teste JVM. Analiza Dart nu a găsit probleme.

Într-o rulare separată au trecut 117 teste selectate, dintre care multe fac parte și din suita completă. Două instanțe Messenger cu microfoane și camere simulate au folosit un releu Mosquitto local prin TLS. Am comparat cadrul JPEG de 1280 × 720 primit cu cel transmis și am verificat că sunetul circulă în ambele direcții. Alte teste acoperă trecerea la calitate redusă, expirarea măsurătorilor de rețea, pierderea unei verificări, revenirea după întreruperea sunetului și respingerea unei comenzi vechi de închidere.

Am verificat semnăturile APK v2 și v3, permisiunile din manifest și codul inclus pentru ARMv7, ARM64 și x86-64. Pentru verificarea Kotlin cu scriptul din proiect, folosește tabelul de resurse public.xml extras din APK-ul 0.66.36, care include textele noii notificări.

Pe telefoane fizice rămân de verificat instalarea peste versiunea anterioară, calitatea camerei și a sunetului, notificarea și închiderea apelului cu ecranul blocat, consumul bateriei și al datelor, plus schimbările între Wi-Fi și rețelele 4G sau 5G.

## Instalare

APK-ul Android are codul 6636 și aceeași cheie de test ca 0.66.35. Fă o copie de siguranță înainte de actualizare. Dezinstalarea șterge datele locale.

Actualizarea declară permisiunea Android FOREGROUND_SERVICE_MICROPHONE pentru apelul activ. Accesul la microfon necesită în continuare permisiunea ta. Nu adaugă servicii Google. Codul Kotlin, Java și Flutter este recompilat. Pachetul păstrează resurse și biblioteci precompilate din Ripplo 0.64.0. Compilarea integrală prin Gradle rămâne de verificat. Vezi [metoda de compilare](https://github.com/lwxifer10000/Messenger-/blob/v0.66.36/VERSIUNE-0.64.5.md).
