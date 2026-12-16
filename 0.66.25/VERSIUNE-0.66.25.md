# Messenger 0.66.25 · Notificări și livrare în fundal

[APK Android de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.25/Messenger-v0.66.25.apk) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.25/SHA256SUMS-0.66.25.txt) · [Cod sursă](https://github.com/lwxifer10000/Messenger-/tree/v0.66.25)

## Mesaje necitite

Dacă lași conversația deschisă și stingi ecranul, Messenger păstrează contorul de mesaje necitite. Același lucru se întâmplă dacă deschizi profilul unui contact peste conversație sau dacă aplicația cere deblocarea. Contorul se resetează când conversația revine în prim-plan și istoricul s-a încărcat.

## Alerte de chat

- Serviciul Android verifică opțiunile grupului înainte să afișeze alerta. În modul pentru mențiuni verifică și descrierea atașamentului, inclusiv textul care nu încape în previzualizare. Mesajele silențioase se păstrează în istoric.
- Cu blocarea aplicației activată, alertele pentru mesaje afișează „Messenger” și „Mesaj nou”. Această schimbare privește conversațiile Messenger. SMS, MMS și apelurile au mecanisme proprii.
- Fiecare conversație are un identificator distinct pentru notificare și pentru deschidere. Anterior, două chaturi puteau folosi același buton de deschidere și ultima alertă o putea înlocui pe prima.
- Primirea unui mesaj nu mai cere permisiuni. Dacă schimbi permisiunea de notificare în Android, Messenger verifică din nou accesul la următoarea alertă.

## Trecerea în fundal

La primirea unui pachet de date local, serviciul alege o singură dată între trimiterea către interfață și salvarea în coada locală. Dacă interfața devine indisponibilă înainte de transmiterea evenimentului, serviciul încearcă să păstreze mesajul pentru reluare. O confirmare de transport nu dovedește citirea sau scrierea definitivă a mesajului în istoric.

Alertele depind de permisiunea pentru notificări, de serviciul activ și de o cale de comunicație disponibilă. Restricțiile Android privind bateria pot întârzia recepția. Oprirea forțată a aplicației întrerupe serviciul. Coada are capacitate limitată și necesită spațiu liber.

## Verificări

Au trecut 794 din 795 de teste Flutter la prima rulare completă. După actualizarea numărului de traduceri așteptat, am rulat din nou cele 18 teste pentru traduceri, notificări și vizibilitatea chatului. Toate au trecut, inclusiv testul care eșuase. Au trecut și cele 151 de teste JVM. Analiza Dart a trecut fără probleme. Pe codul 0.66.24 am reprodus în teste două erori. Aplicația omitea alerta pentru conversația deschisă când devenea inactivă și marca drept citit un mesaj sosit sub o altă pagină. Ambele scenarii trec în 0.66.25. Am verificat și semnătura APK-ului, manifestul Android și includerea codului recompilat pentru ARM, ARM64 și x86-64.

### Probe rămase pe două telefoane Android

1. Lasă o conversație deschisă pe primul telefon, stinge ecranul și trimite mai multe mesaje de pe al doilea. Verifică alerta și contorul înainte de a redeschide chatul.
2. Încearcă un grup cu alerte oprite, apoi doar cu mențiuni. Trimite un mesaj simplu și unul cu @toți. Verifică istoricul și lipsa alertelor duplicate după deblocare.
3. Cu blocarea aplicației activă, trimite mesaje în două conversații. Verifică dacă numele și textul rămân ascunse și dacă fiecare alertă deschide conversația potrivită.
4. Repetă testul la trecerea rapidă în fundal și după o perioadă lungă cu telefonul inactiv. Compară mesajele trimise cu istoricul primit.

## Instalare

APK-ul Android are codul 6625 și aceeași cheie de test ca 0.66.24. Fă o copie de siguranță înainte de actualizare. Dezinstalarea șterge datele locale.

Actualizarea nu adaugă permisiuni sau servicii Google. Codul Kotlin, Java și Flutter este recompilat. Pachetul păstrează resurse și biblioteci precompilate din Ripplo 0.64.0. Compilarea integrală prin Gradle rămâne de verificat. Vezi [metoda de compilare](https://github.com/lwxifer10000/Messenger-/blob/v0.66.25/VERSIUNE-0.64.5.md).
