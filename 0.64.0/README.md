# Messenger 0.64.0 · Android

Versiune de test. Folosește 0.64.3 pentru a evita modificările automate ale configurației radio din versiunile precedente.

Descarcă cele trei părți în același director și păstrează numele fișierelor. Cu 7-Zip, selectează primul fișier, cu extensia .001, apoi alege „Combine files”. Alternativ, folosește comenzile de mai jos în directorul descărcării.

### Linux, macOS sau Termux

```sh
cat Messenger-0.64.0.apk.001 Messenger-0.64.0.apk.002 Messenger-0.64.0.apk.003 > Messenger-0.64.0.apk
shasum -a 256 Messenger-0.64.0.apk
```

### Windows · Command Prompt

```bat
copy /b Messenger-0.64.0.apk.001+Messenger-0.64.0.apk.002+Messenger-0.64.0.apk.003 Messenger-0.64.0.apk
certutil -hashfile Messenger-0.64.0.apk SHA256
```

Verifică valoarea din SHA256SUMS-0.64.0.txt înainte de instalare. Fișierele .001, .002 și .003 se concatenează în ordine, fără extragere sau modificare.
