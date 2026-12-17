# Messenger 0.66.38 pentru Android · Date mobile de rezervă

[APK Android de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.38/Messenger-v0.66.38.apk) · [SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.38/SHA256SUMS-0.66.38.txt) · [Surse Messenger](https://github.com/lwxifer10000/Messenger-/tree/v0.66.38) · [Surse SimpleX Chat 7.1.7](https://github.com/simplex-chat/simplex-chat/tree/v7.1.7)

## Cum activezi funcția

1. Actualizați Messenger pe ambele telefoane Android ARM64. Deschideți conversația obișnuită și asigurați-vă că puteți schimba mesaje local prin Wi-Fi sau Bluetooth.
2. Cât sunteți conectați și aveți și internet, activați **Setări → Rețea → Date mobile de rezervă** pe ambele telefoane. Citiți termenii operatorilor înainte de a accepta. Funcția este oprită implicit.
3. Verificați în profilul contactului că apare **Rută de rezervă prin internet pregătită**. Messenger face schimbul de informații în fundal. Nu trebuie să instalați altă aplicație, să alegeți un pseudonim, să trimiteți invitații SimpleX sau să configurați un server.
4. Scrieți în continuare în aceeași conversație. După pregătirea rutei, telefoanele pot fi departe unul de celălalt și folosesc fiecare propria conexiune la internet.

## Cum se livrează mesajele

- Messenger încearcă legăturile locale disponibile prin Wi-Fi și Bluetooth, apoi Meshtastic/LoRa dacă există un radio conectat și mesajul încape. Așteptarea unei confirmări radio poate dura până la un minut. Dacă livrarea locală reușește, textul nu mai este trimis la releu.
- Dacă legăturile locale nu livrează, Messenger trimite textul criptat prin releele SMP din configurația implicită SimpleX. Android alege conexiunea la internet, inclusiv 4G sau 5G când sunt active. Aplicația nu pornește datele mobile și nu forțează un anumit SIM. Modul exclusiv radio oprește ruta prin internet.
- Dacă expeditorul nu are nicio conexiune, mesajul rămâne în coada locală și Messenger reîncearcă la revenirea conexiunii. Releele pot păstra temporar mesajul criptat când destinatarul este offline. **Livrat** prin această rută înseamnă că Messenger a primit de la destinatar o confirmare după salvarea mesajului. Citirea este o acțiune separată.
- Activarea permite trafic de conectare și sincronizare chiar și când discutați local. Operatorii releelor pot observa adresa IP și orele de conectare. Se pot aplica tarife de date, mai ales în roaming. Nu se trimit SMS-uri automat.

## Limite

Ruta nouă acoperă mesaje text. Apelurile, fișierele și fotografiile își păstrează rutele anterioare. Profilul tehnic și conexiunile private se creează automat. Releul nu poate găsi un contact cu care telefonul nu a pregătit deja o rută. Dacă ambele telefoane sunt deja departe, pregătirea necesită o legătură Messenger funcțională, inclusiv un releu manual deja conectat. După restaurarea unei copii de siguranță, opțiunea rămâne oprită.

Funcția necesită ca Messenger să poată rula. Dacă Android închide procesul, redeschideți aplicația pentru sincronizare. Nu există servicii Google de notificare. Păstrarea pe relee este limitată, iar livrarea nu este garantată dacă mesajul expiră sau dispozitivul își pierde datele. Ecranul separat din 0.66.37 a fost eliminat. Conversațiile din acel ecran rămân în baza de date anterioară și nu sunt importate în conversațiile Messenger.

## Verificări și surse

Au trecut 885 de teste Flutter și 191 de teste JVM. Analiza Dart nu a găsit probleme.

Am testat două instanțe Messenger cu legături locale simulate, biblioteca nativă SimpleX pe Linux și un server SMP privat local. Verificările au inclus pregătirea automată, recuperarea mesajului cu expeditorul deconectat și confirmarea în conversația originală. Testele pentru ordinea rutelor au simulat radioul și schimbarea rețelei. Testarea pe două telefoane fizice, cu operatori mobili, stații Meshtastic și relee publice, rămâne de făcut.

Pachet Android de test semnat cu aceeași cheie ca 0.66.37. Salvați o copie de siguranță înainte de instalare. Codul Flutter a fost recompilat. Modulul Kotlin și Java a rămas neschimbat. Pachetul păstrează componente precompilate din Ripplo 0.64.0 și biblioteca ARM64 din [SimpleX Chat 7.1.7, AGPLv3](https://github.com/simplex-chat/simplex-chat/tree/v7.1.7). Pentru compilare, rulați mai întâi `bash tool/simplex/android.sh` pentru a descărca și verifica biblioteca.

Testele standard rulează cu `flutter test`. Pentru integrarea nativă opțională, indicați în `TEST_SIMPLEX_LIB` biblioteca SimpleX pentru Linux și în `TEST_SMP_FILE` calea fișierului privat cu adresa SMP de pe 127.0.0.1. Rulați `flutter test test/simplex_test.dart`. Folosiți un server local de test cu acces restricționat.
