# Messenger 0.66.68 pentru Android 12+ ARM64

[Descarcă APK-ul de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.68/Messenger-v0.66.68-arm64-v8a.apk) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.68/SHA256SUMS-0.66.68.txt) · [Verificări tehnice](AUDIT-0.66.68.md)

Salvează o copie criptată a conversațiilor și actualizează ambele telefoane peste 0.66.67. Cheia de test rămâne aceeași.

## Cum urmărești FPS-ul în apel

Apelul rămâne la 720p. Pe camerele care declară 60 FPS la această rezoluție în modul normal, Messenger cere explicit intervalul de captură cu cea mai mare valoare minimă disponibilă până la 60 FPS. Dacă telefonul refuză această sesiune, aplicația încearcă din nou la 30 FPS. În funcție de procesor și de conexiune, fluxul se poate adapta și la 45 FPS. Ritmul efectiv poate fi mai mic.

Atinge indicatorul din dreapta sus pentru detalii. Valorile sunt disponibile pe măsură ce WebRTC primește măsurători.

- **Cameră** arată ritmul sursei video raportat de WebRTC. **Limită cameră** arată plafonul solicitat pentru camera selectată.
- **Limită flux** apare când adaptarea reduce plafonul. Săgeata în sus arată ritmul de trimitere, iar săgeata în jos arată ritmul de afișare al imaginii primite.
- Pentru comparație, urmărește valorile după 20 de secunde, în lumină bună, pe ambele telefoane. Camera frontală și cea principală pot avea limite diferite. Un flux la 60 FPS poate consuma mai multe date și mai multă baterie.

![Exemplu de chat și apel cu valori simulate](docs/mostra-0.66.68-chat-apel.png)

## Previzualizări automate

În conversațiile acceptate, Messenger încarcă automat miniaturi pentru linkurile YouTube și TikTok primite care apar pe ecran. Clipul pornește la atingere. Când furnizorul nu oferă imaginea, poți reîncerca manual. Pentru celelalte site-uri, previzualizarea extinsă se încarcă la cerere.

**Confidențialitate** — descărcarea miniaturilor transmite furnizorului adresa IP și identificatorul clipului. Poți dezactiva opțiunea din **Setări → Securitate → Previzualizări video automate**. Previzualizările automate externe rămân oprite în modul exclusiv radio.

Pentru videoclipurile mari primite ca fișiere, acceptă transferul și alege unde salvezi originalul. După salvare, Messenger încearcă să extragă local o miniatură și durata. Aceste informații nu sunt trimise în rețea. Un fișier poate fi salvat corect chiar dacă furnizorul Android sau formatul nu permite extragerea cadrului.

## TikTok și YouTube

Atinge o miniatură pentru a deschide playerul în Messenger. În partea de jos poți pune pauză, derula și controla sunetul. **Închide** oprește redarea. Dacă un furnizor blochează încorporarea, **Pagina video** deschide pagina furnizorului în aceeași fereastră, cu interfața site-ului.

- **TikTok** primește comenzile de activare a sunetului și de repetare. Verifică și volumul multimedia al telefonului. Playerul oficial poate solicita o atingere suplimentară pentru sunet.
- **YouTube** primește preferința pentru interfața și subtitrările în română. Nu toate clipurile au subtitrări sau piste audio în română. YouTube alege rezoluția în funcție de sursă, conexiune și dimensiunea playerului. Când furnizorul raportează schimbarea calității, Messenger afișează rezoluția. În rest apare „Auto”.

Ambele playere solicită ascunderea comenzilor standard. Unele elemente precum sigle, recomandări sau acțiuni sociale sunt controlate de platformă și pot apărea în continuare. Imaginile de test de mai jos ilustrează comenzile Messenger folosind scene locale simulate.

![Exemple de redare cu date simulate](docs/mostra-0.66.68-playere.png)
