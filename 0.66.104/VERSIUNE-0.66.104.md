# Messenger 0.66.104 · build 6704

**Versiune de test pentru Android 12+ ARM64.** Compilată din surse cu Gradle.

[Descarcă APK-ul semnat](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.104/Messenger-v0.66.104-arm64-v8a.apk) · [Surse](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.104/Messenger-0.66.104-surse.zip) · [SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.104/SHA256SUMS-0.66.104.txt)

În Messenger, deschide **Setări → Actualizări → Verifică acum** și confirmă instalarea în Android. Păstrează o copie de siguranță criptată înainte de instalare. Dacă vii de la o versiune anterioară 0.66.77, salvează separat ciornele și copiile SMS/MMS private din Messenger, deoarece migrarea le elimină.

## Ce se schimbă

- SimpleX recalculează termenele dacă ceasul se întoarce în timp. Mesajele acceptate de releu rămân în așteptarea confirmării de la destinatar.
- Chatul încarcă pagini de 80 de mesaje, păstrează informațiile necesare răspunsurilor, reacțiilor și transferurilor active și permite căutarea în întregul istoric. Prima deschidere încă scanează mesajele în loturi.
- Aplicația reduce verificările periodice fără trafic și eliberează paginile inactive. Economia de baterie nu este cuantificată pe telefon.
- Copia automată anterioară se retrage după verificarea uneia noi. La restaurare se verifică înregistrările, iar recuperarea după o oprire include codul pentru copiile viitoare.
- Dacă prima cerere de reconectare a apelului se pierde, apelantul poate repeta cererea fără o invitație nouă.
- Verificările pentru Android 12+ au fost simplificate. Un temporizator vechi nu mai poate opri soneria apelului următor.
- Testele automate includ întreruperi, schimbări de conexiune, redeschiderea istoricului și controlul conținutului APK-ului Debug.
- Pentru actualizările viitoare se verifică destinațiile redirecționărilor și potrivirea versiunii din APK cu cea selectată.

## Instalare de test

Păstrează o copie criptată și codul de recuperare separat. Deschide APK-ul Release semnat peste instalarea 0.66.103 și confirmă actualizarea în Android. Dacă instalarea este refuzată, păstrează aplicația existentă. Dezinstalarea poate șterge datele și cheile. Compatibilitatea a fost verificată pe fișiere. Actualizarea pe telefon și păstrarea datelor după instalare necesită încă probe reale.

| Proprietate | Valoare |
|---|---|
| APK | Messenger-v0.66.104-arm64-v8a.apk |
| Dimensiune | 87.305.694 octeți |
| SHA-256 APK | `a0b88436fd617327405bb3e7d2905ce32b3edf2898ad33199ea962d8c3648706` |
| Pachet | org.meshchat.messenger |
| Semnatar | Messenger Local Test, APK Signature Scheme v3 |
| SHA-256 certificat | `9fec8def5509917e6a1abb0a018e56691df9f3e034ae832ffd2204306fb532d6` |
| Comparație | 0.66.103+6703 → 0.66.104+6704, același certificat și aceleași permisiuni |

Au trecut 1.193 de teste Flutter, 56 de probe suplimentare, 259 de teste JVM pe fiecare variantă și 8 teste Python. Android Lint a raportat 0 erori, 62 de avertismente și 3 sugestii. Dispozitivele fizice nu au fost disponibile.

[Matricea probelor](TEST_MATRIX.md) · [Constatări](AUDIT_FINDINGS.md) · [Securitate](SECURITY_REPORT.md)
