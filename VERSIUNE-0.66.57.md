# Messenger 0.66.57 · Apeluri video pe Wi-Fi și date mobile

[Descarcă APK-ul de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.57/Messenger-v0.66.57.apk) · [SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.57/SHA256SUMS-0.66.57.txt) · [Surse](https://github.com/lwxifer10000/Messenger-/tree/v0.66.57) · [Audit](AUDIT-0.66.57.md)

Fă o copie de siguranță înainte de instalare. Pentru a beneficia de schimbări în ambele direcții, actualizați **ambele telefoane** și păstrați modul **Automat**.

## Ce se schimbă în apel

- Messenger verifică mai multe măsurători consecutive înainte să crească rezoluția. O oscilație scurtă în jurul unui prag poate trece fără să schimbe imaginea. Când legătura slăbește mult, aplicația poate coborî direct la o rezoluție potrivită.
- Pe telefoanele compatibile, Messenger pregătește următoarea configurație video în timp ce transmite imaginea curentă. Folosește o singură cameră. Dacă telefonul este prea cald, economisește energie sau are resurse limitate, aplicația folosește pornirea obișnuită.
- Când un fragment al primei imagini de la noua rezoluție întârzie, receptorul poate păstra cadrul următor pentru a le reda în ordinea corectă. La apelurile prin WebRTC, un fragment poate aștepta scurt eliberarea canalului fără să blocheze sunetul.
- Interfața, orientarea imaginii, controlul camerei, funcția imagine în imagine și alegerea rutelor rămân aceleași. Versiunea folosește în continuare criptarea Messenger și componentele WebRTC existente. Nu cere cont Signal, servicii Google sau permisiuni noi.

## Cum verifici

1. Începeți pe același Wi-Fi, cu ambele telefoane ținute vertical. Mișcați ușor camera în timp ce crește rezoluția și urmăriți imaginea interlocutorului.
2. Repetați cu un telefon pe date mobile și celălalt pe Wi-Fi. Verificați rezoluția și FPS-ul la variații de semnal. Un apel poate rămâne la o rezoluție mai mică dacă astfel păstrează o mișcare mai fluidă.
3. Opriți și reporniți camera în timp ce calitatea se schimbă. Verificați și modul economic, difuzorul și revenirea din imagine în imagine.

În simulare, pauzele la creșterea rezoluției s-au redus. La o scădere bruscă de la 4K la Full HD, pauza a rămas vizibilă. Rezultatele pe telefoane reale depind de cameră, de codor și de rețea. [Vezi măsurătorile și limitele testelor](AUDIT-0.66.57.md).
