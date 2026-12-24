# Messenger 0.66.138 · Test

Android 12+ · ARM64 · 6738 · cheie de test

- În apelurile video de grup, cadrele întârziate nu mai readuc imaginea după oprirea camerei.
- Dacă apare o eroare la captură, aplicația elimină ultima imagine și semnalează oprirea camerei celorlalți participanți.
- Dacă semnalul de oprire se pierde, aplicația retransmite starea camerei la următoarele semnale periodice de prezență, fără pachete suplimentare.
- La reluarea recepției locale după repornire, mesajele din jurnalul criptat păstrează ora primei sosiri.
- Mesajele SimpleX recuperate după repornire păstrează și ele ora primei sosiri, când aceasta există în jurnal.
- În Aspect, animațiile fundalurilor ascunse se opresc și după redimensionarea ferestrei, fără să fie nevoie de derulare.
- Dacă treci de la 0.66.133 sau mai vechi, salvează separat conținutul dorit din Secure Vault înainte de actualizare. Începând cu 0.66.134, conținutul vechi rămâne criptat pe dispozitiv, fără acces din aplicație.
