# Messenger 0.66.41 pentru Android · Primire mai rapidă prin SimpleX

[APK Android de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.41/Messenger-v0.66.41.apk) · [SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.41/SHA256SUMS-0.66.41.txt) · [Surse Messenger](https://github.com/lwxifer10000/Messenger-/tree/v0.66.41) · [Surse SimpleX Chat 7.1.7](https://github.com/simplex-chat/simplex-chat/tree/v7.1.7)

## Ce se schimbă

Pe Android ARM64, Messenger poate citi mesajele imediat ce motorul SimpleX anunță activitate. Până acum, între două verificări treceau 180 ms cu aplicația pe ecran și două secunde în fundal. Noua versiune așteaptă evenimentele separat, astfel încât primirea să nu blocheze trimiterea. Verificarea periodică rămâne pentru reconectare și recuperare. Dacă receptorul de evenimente se oprește, Messenger revine la metoda anterioară.

Actualizează **ambele telefoane**. Cel al destinatarului poate afișa mesajul mai repede, iar cel al expeditorului poate procesa mai repede confirmarea. Setările și asocierile valide se păstrează.

## Rezultatele unei probe locale

Am comparat 0.66.40 cu 0.66.41 folosind două instanțe Messenger, criptarea Signal din proiect, motorul SimpleX pe Linux și un server SMP local. Am trimis câte zece texte pentru fiecare stare a aplicației destinatarului și fiecare versiune. Expeditorul a rămas în prim-plan. Am măsurat de la inițierea trimiterii până la apariția textului în conversația destinatarului și până la confirmarea livrării la expeditor.

| Destinatar | Timp median | 0.66.40 | 0.66.41 |
|---|---|---:|---:|
| În prim-plan | Până la primire | 133 ms | 93 ms |
| În prim-plan | Până la confirmare | 292 ms | 247 ms |
| În fundal | Până la primire | 1.757 ms | 59 ms |
| În fundal | Până la confirmare | 1.899 ms | 210 ms |

Valorile sunt rotunjite la milisecundă. Proba simulează trecerea în fundal cu procesul activ. Diferențele dintre cele două stări în aceeași versiune pot ține de variația probei. Pe telefoane fizice, viteza mai depinde de operator, semnal, servere și restricțiile Android. Dacă Android oprește complet Messenger, sincronizarea se reia la redeschidere.

## Ordinea rutelor

Pentru texte, Messenger încearcă întâi Wi-Fi local, Bluetooth și LoRa când sunt disponibile, apoi SimpleX și în final MQTT. Încercările radio, reconectarea și căderea unui server pot adăuga timp înaintea livrării. Un mesaj deja preluat de SimpleX poate aștepta destinatarul offline.

Pentru MQTT automat, pe ambele telefoane deschide **Setări → Rețea** și activează **Date mobile de rezervă** și **MQTT după SimpleX**. Conexiunile de rezervă la Mosquitto, EMQX și HiveMQ se pregătesc din timp. Operatorii acestor servicii publice de test văd adresa IP, momentele conectării și volumul traficului. Conținutul rămâne criptat. Vezi [configurarea și limitele versiunii 0.66.40](https://github.com/lwxifer10000/Messenger-/blob/v0.66.40/VERSIUNE-0.66.40.md).

Apelurile audio și video prin internet folosesc în continuare un releu MQTT comun, cu **Apeluri prin internet** activat pe ambele telefoane. Releele SMP transportă mesaje. [SimpleX Chat folosește WebRTC și servere TURN pentru apeluri](https://github.com/simplex-chat/simplex-chat/blob/v7.1.7/docs/WEBRTC.md). Messenger nu include încă această integrare.

## Verificări

Au trecut 902 de teste Flutter și 191 de teste JVM. Analiza Dart nu a găsit probleme.

Am verificat revenirea la verificările periodice, oprirea ascultării la dezactivare și în modul exclusiv radio, recuperarea mesajelor offline și trecerea între două servere SMP locale, urmată de MQTT simulat după oprirea ambelor servere. Testele pe telefoane fizice, pe date mobile și prin releele publice rămân de făcut.

APK-ul folosește aceeași cheie de test ca 0.66.40 și aceleași permisiuni Android. Fă o copie de siguranță înainte de instalare. Codul Flutter a fost recompilat. Modulul Kotlin și Java a rămas neschimbat. Pachetul păstrează componente precompilate din Ripplo 0.64.0 și biblioteca ARM64 din SimpleX Chat 7.1.7, AGPLv3. Înainte de compilare, rulează `bash tool/simplex/android.sh` pentru a descărca și verifica biblioteca. Testele standard rulează cu `flutter test`.
