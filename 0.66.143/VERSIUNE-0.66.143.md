# Messenger 0.66.143 · Test

Android 12+ · ARM64 · 6743 · cheie de test

- Ștergerea conversației neutralizează intrările locale restante chiar dacă eliminarea lor eșuează.
- La salvarea unui mesaj retrimis, SimpleX curăță și copiile de recuperare ale aceluiași mesaj.
- Android păstrează eticheta validată pentru aceeași identitate la o eroare temporară de resigilare și reîncearcă limitat.
- Apelurile video de grup așteaptă progres nou după expirarea imaginii, inclusiv după întreruperi parțiale.
- La saturarea jurnalelor SimpleX, aplicația încearcă salvarea directă în istoricul criptat pentru a putea procesa confirmări și apeluri dacă istoricul încă permite scrierea.
- Modul Echilibrat reduce menținerea procesorului activ și căutările de dispozitive când Messenger este inactiv în fundal, pe baterie.
- Dacă treci de la 0.66.133 sau mai vechi, salvează separat conținutul dorit din Secure Vault înainte de actualizare. Începând cu 0.66.134, conținutul vechi rămâne criptat pe dispozitiv, fără acces din aplicație.
