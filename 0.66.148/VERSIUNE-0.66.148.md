# Messenger 0.66.148 · Test

Android 12+ · ARM64 · 6748 · cheie de test

- Când stocarea refuză scrierile, Messenger păstrează mai compact mesajele în memorie pentru ca semnalizarea apelurilor să poată continua în timpul unui val de mesaje. La saturarea cozii, apelurile pot întârzia în continuare.
- La recuperarea mesajelor, o reacție cu format invalid în jurnalul principal nu mai blochează citirea unei copii valide. Livrarea se confirmă după salvare.
- Dacă treci de la 0.66.133 sau mai vechi, salvează separat conținutul dorit din Secure Vault înainte de actualizare. Începând cu 0.66.134, conținutul vechi rămâne criptat pe dispozitiv, fără acces din aplicație.
