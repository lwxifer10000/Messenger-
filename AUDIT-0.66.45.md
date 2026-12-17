# Verificări tehnice pentru Messenger 0.66.45

## Alegerea rutei de apel

În 0.66.44 disponibilitatea locală SimpleX putea avea prioritate chiar dacă numai MQTT era pregătit la ambele capete. Un telefon care nu autorizase WebRTC ignora invitația. Mesajele puteau funcționa în continuare.

În 0.66.45, când există două opțiuni pentru o invitație prin internet, aplicația verifică mai întâi dacă destinatarul poate răspunde prin SimpleX. Verificarea se face în mesajele de control criptate ale contactului. Folosește o valoare aleatorie de 16 octeți și nu include cheia media, adrese ICE, descrierea SDP sau conținut audio-video. Răspunsul trebuie să corespundă contactului și verificării în curs. O schimbare a rețelei invalidează rezultatul vechi.

Apelantul așteaptă cel mult 2,5 secunde. La eroare sau expirare, Messenger verifică din nou disponibilitatea apelurilor prin MQTT pe ambele telefoane. Dacă MQTT a dispărut, aplicația poate încerca ruta SimpleX rămasă disponibilă. Cu o singură rută nu se introduce acest timp de verificare. Versiunile fără acest mecanism nu vor răspunde la probă.

O verificare nu pornește camera, captarea audio ori notificarea pe telefonul destinatarului. După trimiterea invitației, un răspuns întârziat nu schimbă ruta. La eșecul WebRTC, butonul de reîncercare prin MQTT pornește un apel nou cu identificator nou și necesită o rută MQTT autorizată. SIM rămâne separat.

## Rezultate

- Au trecut toate cele 954 de teste Flutter și 209 teste JVM. Analiza Dart pentru lib, test și tool/simplex nu a raportat probleme.
- Testele noi acoperă alegerea SimpleX, lipsa acordului WebRTC la destinatar, eșecul trimiterii prin SMP, răspunsul întârziat, anularea în timpul verificării, reîncercarea explicită după eșecul WebRTC, lipsa unei rute MQTT autorizate și butonul din conversație.
- Două teste de integrare au rulat întâi cu un releu MQTT simulat, apoi cu Mosquitto prin TLS pe 127.0.0.1. Am folosit un server SMP local, două motoare SimpleX Chat 7.1.7 pe Linux, criptare Signal în două procese JVM și capete WebRTC aiortc pentru ruta directă. Am simulat date mobile la apelant și Wi-Fi la destinatar.
- Când ambele telefoane au confirmat SimpleX, cele două canale WebRTC s-au deschis și datele audio și video sintetice au ajuns în ambele sensuri. Cu apelurile WebRTC dezactivate la destinatar, datele au circulat prin MQTT fără inițializare ICE. Am verificat o singură alertă pentru fiecare apel și cozi de mesaje goale.
- Am verificat semnătura APK-ului, compatibilitatea certificatului cu 0.66.44, manifestul fără permisiuni suplimentare, resursele originale ale pictogramei și existența codului actualizat în pachet. Verificarea DEX nu a identificat referințe la Google Play Services sau Firebase. Pachetul păstrează resurse și biblioteci precompilate din Ripplo 0.64.0.

## Ce rămâne de verificat pe dispozitive

Aceste probe nu măsoară latența rețelelor mobile, comportamentul în fundal, acustica telefonului, camera Android, disponibilitatea releelor publice sau un server TURN extern. Un răspuns prin SimpleX confirmă semnalizarea la momentul probei. WebRTC poate întâmpina restricții de rețea la conectarea după răspuns. Pentru instrucțiuni consultă [ghidul versiunii](VERSIUNE-0.66.45.md).

SHA-256 pentru APK

```text
c09007811b88d2c4af2e0cd60d91acc513e4ec566f72d5d4c9fc8e1cad154ef6
```
