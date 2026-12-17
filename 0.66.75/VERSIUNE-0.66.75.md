# Messenger 0.66.75 pentru Android 12+ ARM64

[Descarcă APK-ul de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.75/Messenger-v0.66.75-arm64-v8a.apk) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.75/SHA256SUMS-0.66.75.txt) · [Verificări tehnice](AUDIT-0.66.75.md)

Versiune de test pentru telefoane și tablete Android 12 sau mai noi, cu procesor ARM64. Pachetul păstrează identificatorul și cheia de semnare din 0.66.74. Instalează peste versiunea anterioară, fără să dezinstalezi Messenger. Este recomandată o copie de siguranță criptată înainte de instalare.

## Cum actualizezi

1. Deschide **Setări → Actualizări → Verifică acum**.
2. Apasă **Actualizează** sau **Instalează**. Dacă Android cere permisiunea de a instala aplicații din această sursă, acord-o aplicației Messenger și revino.
3. Confirmă instalarea în Android. În setări ar trebui să apară versiunea **0.66.75**.

## Fișiere offline prin SimpleX XFTP

Într-o conversație individuală asociată prin SimpleX, alege **+ → Fișier → SimpleX XFTP**. După încărcarea completă, destinatarul poate descărca fișierul când revine online, inclusiv după deconectarea expeditorului. Fișierele criptate sunt păstrate temporar de releele XFTP. Actualizează ambele telefoane la 0.66.75 sau mai nou înainte de folosire.

Pentru XFTP, alege un fișier de până la 999 MB. **Transfer direct** păstrează limitele anterioare de până la 2 GB prin internet sau Bluetooth și peste 2 GB prin Wi-Fi local. **Galerie** continuă să folosească transferul existent.

## Cum trimiți când interlocutorul este offline

1. Verifică asocierea prin SimpleX și conectează telefonul expeditorului la internet. În chatul individual apasă **+ → Fișier → SimpleX XFTP**. Poți alege și o fotografie sau un clip ca document.
2. Verifică numele, mărimea și destinatarul. Apasă **Trimite**. Ține Messenger deschis până apare **Încărcat · se așteaptă descărcarea**. Acum poți deconecta telefonul expeditorului.
3. Pe telefonul destinatarului, deschide chatul și apasă **XFTP · Descarcă**. După verificare, fișierul rămâne criptat în spațiul privat al aplicației. Apasă din nou pentru a salva o copie în locația aleasă.
4. Cele două bife de livrare apar după verificarea fișierului pe telefonul destinatarului și întoarcerea confirmării. Pentru un document XFTP nu se confirmă citirea conținutului.

## Limite

- Opțiunea apare când există o rută SimpleX activă la expeditor pentru contactul asociat. Ambele dispozitive au nevoie de internet, la momente diferite. Versiunile mai vechi pot ignora invitațiile noi.
- Păstrarea pe relee este temporară. Descarcă fișierul cât mai curând. După expirare, poate fi necesară o trimitere nouă. Nu există un termen universal garantat.
- Asigură spațiu liber pentru copia locală criptată și pentru fișierele temporare. Conexiunile mobile pot genera costuri. Aplicația nu garantează finalizarea dacă Android închide procesul în timpul transferului.
- XFTP se folosește din **Fișier** în conversații individuale. Modul de trimitere prin **Galerie**, grupurile și Meshtastic rămân separate.
- Pentru bifele pline din conversațiile obișnuite, activează **Setări → Securitate → Confirmări de citire** pe ambele dispozitive. [Detaliile versiunii 0.66.74](VERSIUNE-0.66.74.md).

[Rezultate și limite](AUDIT-0.66.75.md)
