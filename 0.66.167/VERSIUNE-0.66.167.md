# Messenger 0.66.167

Android ARM64 · 6767 · Test

- Messenger verifică arhiva criptată și posibilitatea de a redeschide cheile pe telefonul nou înainte de înlocuirea profilului.
- Dacă importul eșuează înainte de confirmarea internă, aplicația revine la datele anterioare. După o oprire forțată, recuperarea se reia la redeschidere. După confirmare, aplicația finalizează importul.
- Profilul importat se deschide local înainte de pornirea comunicațiilor. Pentru restaurare folosește fișierul criptat și codul de 30 de cifre. Salvează separat profilul de pe telefonul destinație dacă dorești să îl păstrezi și alege din nou dosarul pentru copii automate după import.
- Serviciul Android poate relua recepția SimpleX autorizată la pornire înainte de afișarea interfeței, în limitele impuse de sistem.

## Limite

Migrarea între două telefoane, Android Keystore pe dispozitive fizice, Doze și consumul bateriei nu au fost verificate fizic pentru această versiune. Se păstrează cheia de test.
