# Messenger 0.66.34 · Apeluri primite în fundal pe Android

[APK Android de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.34/Messenger-v0.66.34.apk) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.34/SHA256SUMS-0.66.34.txt) · [Cod sursă](https://github.com/lwxifer10000/Messenger-/tree/v0.66.34)

Când Messenger rulează în fundal și primește un apel prin releul de internet, telefonul poate afișa o notificare de apel cu butoanele **Răspunde** și **Respinge**. Dacă treci la altă aplicație în timp ce telefonul sună, notificarea rămâne disponibilă pentru timpul rămas din cele 45 de secunde de apelare.

**Limita principală** este că aplicația și conexiunea la releu trebuie să rămână active. Dacă Android suspendă procesul, întrerupe rețeaua sau oprești forțat Messenger, poți pierde apelul fără să primești o notificare. Versiunea nu introduce servicii Google, un server pentru notificări sau un serviciu de repornire a aplicației.

## Configurare

1. Instalați 0.66.34 pe ambele telefoane pentru a beneficia amândoi de notificări. Setările pentru contactele din 0.66.33 se păstrează.
2. În conversație, apăsați pe numele contactului, configurați același releu MQTT cu TLS și activați **Apeluri prin internet** pe fiecare dispozitiv. Așteptați **Apeluri prin internet disponibile**. [Ghidul cu imagini pentru relee și calitatea video](https://github.com/lwxifer10000/Messenger-/blob/v0.66.33/VERSIUNE-0.66.33.md) descrie și limitele de confidențialitate.
3. În setările Android pentru Messenger, permiteți notificările și verificați canalul **Apeluri**. Afișarea pe tot ecranul depinde de versiunea Android, permisiuni și setările telefonului. Pe Android 14 și versiunile ulterioare, când accesul la ecran complet este oprit, Messenger folosește notificarea de apel.
4. Pentru a răspunde, acordați permisiunea de microfon. Camera se activează separat, la alegerea fiecărei persoane.

## Ce s-a schimbat

- Butonul **Răspunde** funcționează și când apelul a început să sune înainte ca aplicația să primească acțiunea Android. Messenger verifică identitatea contactului și apelul curent înainte să răspundă. Pentru un apel prin internet, telefonul poate cere deblocarea.
- **Respinge** poate fi folosit pe ecranul de apel fără să deschizi conversația. Un buton dintr-o alertă anterioară nu poate respinge alt apel. Un refuz întârziat nu închide o convorbire deja acceptată.
- Ecranul Android afișat peste blocare pentru apelurile prin internet arată numele aplicației. Dacă activezi blocarea Messenger, aplicația ascunde și numele apelantului din notificarea transmisă către Android. Verifică și opțiunile de confidențialitate ale ecranului blocat din telefon.
- Dacă apelantul renunță sau timpul expiră în timp ce alerta este afișată în fundal, Messenger oprește soneria și solicită o notificare de apel pierdut. Aceasta folosește canalul pentru mesaje. Respingerea manuală este înregistrată separat în conversație.

## Verificări

Au trecut 862 de teste Flutter și 187 de teste JVM. Analiza Dart nu a găsit probleme.

Testele automate acoperă inclusiv acțiunile expirate sau repetate, răspunsul în timpul soneriei, refuzul trimis către celălalt telefon simulat și anularea unui apel. Am verificat transportul prin Mosquitto cu TLS local, cu identități Signal simulate și date de test. Testele JVM verifică regulile de acceptare a acțiunilor. Ele nu afișează interfața unui telefon Android real.

Pentru o probă pe două telefoane, folosiți rețele diferite. Pe telefonul care primește apelul, apăsați Acasă și păstrați Messenger în fundal. Testați pe rând răspunsul, respingerea și anularea de pe celălalt telefon. Repetați cu ecranul blocat și după câteva minute de inactivitate. Verificați că sunetul se oprește, că nu pornește camera și că nu rămân alerte active după încheiere.

Recepția pe rețele mobile reale, efectele economisirii bateriei, soneria, vibrația și afișarea pe ecranul blocat rămân de verificat pe dispozitive fizice.

## Instalare

APK-ul Android are codul 6634 și aceeași cheie de test ca 0.66.33. Fă o copie de siguranță înainte de actualizare. Dezinstalarea șterge datele locale.

Actualizarea nu adaugă permisiuni sau servicii Google. Codul Kotlin, Java și Flutter este recompilat. Pachetul păstrează resurse și biblioteci precompilate din Ripplo 0.64.0. Compilarea integrală prin Gradle rămâne de verificat. Vezi [metoda de compilare](https://github.com/lwxifer10000/Messenger-/blob/v0.66.34/VERSIUNE-0.64.5.md).
