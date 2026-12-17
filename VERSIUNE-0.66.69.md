# Messenger 0.66.69 pentru Android 12+ ARM64

[Descarcă APK-ul de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.69/Messenger-v0.66.69-arm64-v8a.apk) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.69/SHA256SUMS-0.66.69.txt) · [Verificări tehnice](AUDIT-0.66.69.md)

Versiune de test pentru telefoane și tablete Android 12 sau mai noi, cu procesor ARM64. Pachetul păstrează identificatorul și cheia de semnare din 0.66.68. Instalează peste versiunea anterioară, fără să dezinstalezi Messenger. Este recomandată o copie de siguranță criptată înainte de instalare.

## Cum actualizezi din aplicație

1. Deschide **Setări → Actualizări → Verifică acum**. Poți folosi Wi-Fi sau date mobile.
2. Apasă **Actualizează** în fereastra afișată. Dacă ai amânat actualizarea, poți apăsa **Instalează** în cardul din setări.
3. Dacă Android cere permisiunea de instalare din această sursă, acord-o aplicației Messenger și revino. Când pornești din 0.66.68, poate fi necesar să apeși din nou **Instalează**. De la 0.66.69, Messenger continuă automat la revenirea în aplicație dacă permisiunea a fost acordată.
4. Urmărește progresul în **Actualizări**. Confirmă instalarea în Android. Dacă ai trecut în altă aplicație, verifică și notificările.
5. După instalare, verifică versiunea curentă din setări.

Dacă versiunea instalată nu găsește actualizarea, folosește linkul APK de mai sus. Dacă Android semnalează o semnătură incompatibilă, păstrează aplicația instalată și verifică proveniența pachetului. Dezinstalarea poate șterge datele locale.

**Actualizare automată** permite inclusiv notificarea în fundal pentru o nouă versiune de test dacă folosești deja acest canal. Sistemul Android planifică verificările în funcție de rețea și baterie. Versiunile stabile nu primesc oferte de test. Verificarea manuală rămâne disponibilă când dezactivezi opțiunea automată.

## Cum citești bifele

| Simbol | Semnificație |
| --- | --- |
| Cerc punctat | Mesaj în așteptare, în curs de criptare sau de trimitere. Progresul unui atașament se afișează separat. |
| O bifă încercuită | Releul a preluat mesajul, Android a preluat SMS-ul sau o parte din grup a primit mesajul. |
| Două bife încercuite | Livrare confirmată. În grup, toți destinatarii au confirmat livrarea. Pentru SMS depinde de raportul operatorului. |
| Semn de exclamare | Trimiterea a eșuat sau starea SMS-ului este incertă. Verifică detaliile înainte de retrimitere. |

Atinge un mesaj trimis pentru detalii. Messenger nu transmite confirmări de citire. Doar mesajele tale au aceste simboluri.

![Conversație de exemplu în tema întunecată cu date simulate](test/goldens/messenger-bife69-dark.png)

Pentru apeluri și redarea clipurilor, consultă [ghidul 0.66.68](VERSIUNE-0.66.68.md).
