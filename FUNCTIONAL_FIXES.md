# Regresii și remedieri

Se verifică izolarea confirmărilor de citire la paginarea istoricului.

## F01 · P1 · Confirmări automate în afara ecranului

În ChatView, încărcarea istoricului era suficientă pentru a consuma toate ID-urile nevăzute. Proba cu 100 de mesaje marca p20 citit alături de p99 fără derulare. Commit 013701b limitează confirmările la rândurile care intersectează zona vizibilă după afișare și la oprirea derulării. Păstrează ID-urile celorlalte pagini în limita ferestrei existente de 256. Contorul local se stinge la capătul istoricului. Testul „only messages in the viewport produce read receipts” reproduce apoi verifică p99, p20 și p0. 61/61 în rularea țintită. Citirea intenționată din meniul listei rămâne distinctă. Vizibilitatea unui rând nu dovedește atenția utilizatorului.

## F02 · P1 · O fotografie neautentificată bloca istoricul

O înregistrare binară deteriorată în blobs oprea încărcarea ambelor tipuri de istoric. Testele „damaged preview does not block authenticated history” au eșuat cu decrypt_failed. Încărcarea anticipată izolează numai această eroare la nivelul imaginii și scrie un diagnostic fără identificatori. Mesajele valide rămân accesibile. Citirea explicită a imaginii continuă să refuze datele. Cele două variante au trecut. Datele corupte nu pot fi reconstituite.

## F03 · P2 · Asocierea miniaturii cu atașamentul curent

Reproducere cu obiecte deja în memorie și o versiune pe disc. Calea paginată pierdea miniatura autentificată. Calea completă putea atașa octeții imaginii anterioare unui atașament înlocuit. Ambele trec prin aceeași verificare a tipului și identității atașamentului. Testele „authenticated image prefetch follows the live attachment” au trecut în ambele variante după două eșecuri inițiale. 14/14 în suita țintită de istoric pentru F02 și F03.

## F04 · P1 · Ascultătorul local se oprea la primul client defect

Bucla LAN, Wi-Fi Direct și Wi-Fi Aware trata excepțiile în exteriorul întregii bucle. La BLE L2CAP, o citire eșuată putea opri acceptarea, iar condiția de reluare nu identifica exclusiv serverul curent. Reproducerea izolată a fluxului vechi pe JVM, cu o excepție injectată la primul client TCP local, a oprit bucla înaintea celui de-al doilea client. În 3c55dac, acceptPeers separă încercările, aplică o pauză progresivă limitată la 5 secunde, oprește la întrerupere sau permisiune retrasă și evită adresele în mesajul de eroare. Testul verifică octetul 42 primit prin a doua conexiune, oprirea și revocarea. Rămâne necesară proba fizică pe fiecare adaptor.

## F05 · P2 · Resurse nerevendicate la conectare sau oprire

La excepție înainte de transferul către StreamLink, socketul nu era închis explicit. Acum handoff închide resursa în caz de eșec și propagă excepția inițială. La oprirea serverului, o acceptare întârziată închide clientul. Noul cod se aplică și conectării la distanță, precum și operației bind pentru Wi-Fi Direct și Aware. SocketAdmissionTest verifică proprietatea, închiderea și revenirea. Cele patru probe F04/F05 au eșuat în reproducerea izolată a logicii vechi și au trecut cu funcțiile reale, inclusiv în suita Gradle Release. Nu au fost rulate pe modem, pe BLE sau pe Android fizic.

## Localizarea exactă la revizia 3c55dac

| Defect | Risc | Zone de cod | Înainte | Acum |
|---|---|---|---|---|
| F01 | P1 | lib/ui/views/conversation_view.dart 807, lib/core/messenger_reads.dart 42, messenger_messages.dart markRead | 1 eșec direct, p20 fals vizibil | FIXED · D-585 |
| F02 | P1 | lib/core/messenger_messages.dart 1311, 1382, 1465 | 2 eșecuri de autentificare propagate la tot istoricul | FIXED · D-509, D-511 |
| F03 | P2 | lib/core/messenger_messages.dart 1337, 1396, 1471 | 2 eșecuri de asociere a miniaturii | FIXED · D-507, D-510 |
| F04 | P1 | transport/SocketAdmission.kt 21, lan/LanTransport.kt 47, wifidirect/WifiDirectTransport.kt 356, wifiaware/WifiAwareTransport.kt 79, ble/l2cap/BleL2cap.kt 40 | excepția întrerupea bucla în reproducerea izolată | FIXED · Release-2617, Release-2619 |
| F05 | P2 | transport/SocketAdmission.kt 7, lan/LanTransport.kt 226, wifidirect/WifiDirectTransport.kt 326 și 349, wifiaware/WifiAwareTransport.kt 72 și 201, ble/l2cap/BleL2cap.kt 66 | resursă neînchisă la eșec sau la oprire simultană | FIXED · Release-2616, Release-2618 |

P1 indică impact asupra accesului la conversație, confidențialității sau disponibilității serviciului. P2 indică o problemă de fiabilitate. F04 și F05 sunt validate la nivelul logicii JVM comune. Revocarea permisiunii oprește ascultarea. Repornirea reală la acordarea din nou a permisiunii rămâne de verificat pe Android. Niciuna dintre remedieri nu schimbă structura bazei de date, formatul pachetelor sau primitivele criptografice.
