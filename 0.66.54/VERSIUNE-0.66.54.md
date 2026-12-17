# Messenger 0.66.54 · Apeluri video la 30 și 60 FPS

[Descarcă APK-ul de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.54/Messenger-v0.66.54.apk) · [SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.54/SHA256SUMS-0.66.54.txt) · [Surse](https://github.com/lwxifer10000/Messenger-/tree/v0.66.54) · [Audit](AUDIT-0.66.54.md)

Fă o copie de siguranță înainte de instalare. **Actualizați ambele telefoane și lăsați modul Automat activ.** Nu trebuie să selectați manual frecvența.

## Când trece apelul la 60 FPS

Messenger verifică ce poate captura și comprima camera ta la rezoluția curentă și ce poate reda telefonul interlocutorului. Cele două direcții se adaptează independent. De exemplu, poți primi 60 FPS și trimite 30 FPS dacă folosiți camere diferite.

Apelul începe la o frecvență prudentă. Aplicația crește rezoluția și încearcă 30 FPS pe dispozitive compatibile. Pentru a trece la 60 FPS are nevoie de o conexiune stabilă, cu întârzieri mici, și de șase rapoarte consecutive care confirmă cel puțin 26 FPS la ambele capete ale transmisiei. Lasă câteva zeci de secunde pentru adaptare. Un telefon poate permite 60 FPS la Full HD și doar 30 FPS la 4K.

Dacă se aglomerează rețeaua, încetinește procesarea sau telefonul se încălzește, Messenger poate reveni la 30 FPS sau mai puțin. Economisirea bateriei din Android limitează apelurile la cel mult 30 FPS pe telefonul respectiv. Modul **Economic** din Messenger rămâne disponibil prin apăsarea indicatorului și reduce suplimentar calitatea transmisiei tale.

## Cum urmărești rezultatul

În dreapta sus, **↓** indică numărul de cadre primite pe secundă și **↑** pe cel de cadre trimise. Valorile se actualizează aproximativ o dată pe secundă. Dacă vezi 52 FPS în timpul unei încercări la 60 FPS, aceea este valoarea măsurată. Rezoluția afișată se referă la camera ta.

## Compatibilitate și consum

- Profilurile noi funcționează pe telefoane cu Android 10 sau mai recent și accelerare hardware H.264. Ambele telefoane trebuie să accepte frecvența la rezoluția selectată. Unele dispozitive permit 60 FPS doar la înregistrări în aplicația lor de cameră.
- Sunt posibile 30 sau 60 FPS pe Wi-Fi local și pe internet prin WebRTC sau MQTT, în limitele fiecărei rute. Pentru SimpleX pe Android este necesar ARM64. Pe legături mai lente sau în apeluri cu versiuni vechi rămân disponibile modurile anterioare.
- La 4K și 60 FPS, ținta de 10 Mbps înseamnă aproximativ 75 MB pe minut într-o singură direcție. Cu ambele camere la acest nivel, consumul poate depăși 150 MB pe minut după includerea traficului suplimentar.

[Rezultatele testelor și pragurile folosite](AUDIT-0.66.54.md)
