# Messenger 0.66.5 · Organizarea SMS-urilor

[APK Android de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.5/Messenger-v0.66.5.apk) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.5/SHA256SUMS-0.66.5.txt) · [Cod sursă](https://github.com/lwxifer10000/Messenger-/tree/v0.66.5)

> **Testează pe un telefon secundar.** Poți pierde MMS-uri dacă alegi Messenger ca aplicație implicită. Dacă folosești MMS sau RCS, păstrează aplicația actuală. Fă o copie de siguranță separată a istoricului SMS.

Deschide **Mesaje SMS**. Ai nevoie de Messenger ca aplicație SMS implicită. Vezi [activarea și alegerea cartelei](https://github.com/lwxifer10000/Messenger-/blob/v0.66.3/VERSIUNE-0.66.3.md) și [rapoartele de livrare](https://github.com/lwxifer10000/Messenger-/blob/v0.66.4/VERSIUNE-0.66.4.md).

<p>
<img src="https://raw.githubusercontent.com/lwxifer10000/Messenger-/v0.66.5/test/goldens/messenger-sms-drafts-dark.png" width="270" alt="Ciornă SMS cu date de test">
<img src="https://raw.githubusercontent.com/lwxifer10000/Messenger-/v0.66.5/test/goldens/messenger-sms-native-dark.png" width="270" alt="Conversație de test cu două cartele SIM">
</p>

## Căutare și arhivare

Alege dosarul și scrie un fragment de text sau un număr. Căutarea include și SMS-urile mai vechi decât prima pagină și acceptă text românesc fără diacritice. Deschide un rezultat ca să vezi mesajele potrivite din conversație. Apasă **Arată conversația** pentru a elimina căutarea. Acțiunea de marcare drept citite se aplică numai SMS-urilor încărcate din lista curentă.

Într-o conversație fără text nesalvat, apasă rotița de setări și alege **Arhivează conversația**. Pentru a o readuce, deschide **Arhivă**, intră în conversație și alege **Scoate din arhivă** din setări. Arhivarea păstrează notificările și mesajele noi din aceeași conversație în arhivă.

## Expeditori blocați și spam

- În setările conversației alege **Blochează expeditorul** sau **Marchează expeditorul ca spam**. Messenger mută istoricul acelui expeditor în **Blocate** sau **Spam** și oprește notificările SMS pentru el. Poți derula orizontal lista dosarelor.
- Pentru a reveni, deschide conversația și apasă **Deblochează expeditorul** sau **Permite acest expeditor**. A doua opțiune creează o excepție pentru filtrul automat. O poți elimina din setările conversației.
- În setările SMS poți activa **Filtru antispam local**. Este oprit implicit. Caută în mesajele primite combinații de linkuri și expresii suspecte în română sau engleză. Filtrul se aplică și istoricului. Poate greși în ambele sensuri. Verifică periodic dosarul **Spam**.
- Blocarea este locală în Messenger. SMS-urile rămân în istoricul Android. Operatorul poate livra în continuare mesaje și apeluri. Se ignoră spațiile și separatorii uzuali din numere, dar un număr național și varianta sa cu prefix internațional pot necesita reguli separate. Aplicațiile SMS alternative nu preiau aceste reguli.

## Ciorne

Scrie mesajul, apasă săgeata înapoi și alege **Salvează ciorna**. Ciornele salvate explicit se păstrează pe acest telefon cu criptare AES-GCM și o cheie din Android Keystore. Nu fac parte din copiile de siguranță Messenger. Dezinstalarea sau ștergerea datelor aplicației le poate elimina.

În **Ciorne**, deschide textul, verifică numărul și cartela, apoi confirmă trimiterea. Dacă SIM-ul salvat lipsește, trebuie ales altul. Poți modifica textul și salva din nou sau poți reveni și alege **Șterge ciorna**. Dacă Android acceptă cererea de expediere, Messenger elimină ciorna. Verifică apoi starea în istoricul SMS. Acceptarea cererii nu confirmă livrarea.

## Confidențialitate și verificări

SMS-urile prin operator nu au criptare de la un capăt la altul și pot fi taxate. Căutarea, regulile și filtrarea rulează local. Nu au fost adăugate permisiuni sau servicii Google. Testele au folosit date simulate. Instalarea, Android Keystore, recepția în fundal și comportamentul pe rețele mobile necesită verificări pe telefoane fizice.

APK-ul Android are codul 6605 și aceeași cheie de test ca 0.66.4. Codul Kotlin, Java și Flutter este recompilat. Pachetul păstrează resurse și biblioteci precompilate din Ripplo 0.64.0. Compilarea integrală prin Gradle rămâne de verificat. Vezi [metoda de compilare](https://github.com/lwxifer10000/Messenger-/blob/v0.66.5/VERSIUNE-0.64.5.md).
