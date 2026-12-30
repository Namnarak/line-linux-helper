# LINE Linux Helper — คู่มือภาษาไทย

โปรเจกต์นี้เป็น **community helper แบบไม่เป็นทางการ** สำหรับช่วยติดตั้ง LINE Desktop รุ่น Windows บน Linux ผ่าน Wine

> **สำคัญ:** นี่ **ไม่ใช่ LINE Installer อย่างเป็นทางการ** และไม่มีความเกี่ยวข้อง/รับรองโดย LY Corporation หรือ LINE
>
> Repo นี้ **ไม่มีการ bundle ไฟล์ LINE**, ไม่ mirror, ไม่แจก EXE/DLL ของ LINE, ไม่ decode, ไม่ decompile, ไม่ reverse-engineer และไม่ patch ตัว `LINE.exe`
>
> ตอนติดตั้ง helper จะดาวน์โหลด Windows bootstrap installer จาก **CDN ทางการของ LINE (`desktop.line-scdn.net`) โดยตรง** แล้วให้ installer ของ LINE จัดการตัวแอปเอง

## ติดตั้ง — คำสั่งเดียว

เปิด Terminal จาก Desktop session แล้วรัน:

```bash
curl -fsSL https://raw.githubusercontent.com/Namnarak/line-linux-helper/main/bootstrap.sh | bash
```

ระบบจะติดตั้ง dependency, เตรียม Wine prefix แยก, ดาวน์โหลด LINE จาก CDN ทางการ, ตรวจสุขภาพระบบ และเปิด LINE ให้อัตโนมัติ

หากต้องการติดตั้งอย่างเดียวโดยไม่เปิด LINE อัตโนมัติ:

```bash
curl -fsSL https://raw.githubusercontent.com/Namnarak/line-linux-helper/main/bootstrap.sh | bash -s -- --no-launch
```

หากต้องการตรวจ source ก่อนติดตั้ง:

```bash
git clone https://github.com/Namnarak/line-linux-helper.git
cd line-linux-helper
./install.sh
```

หลังติดตั้งยังใช้คำสั่งดูแลระบบได้:

```bash
line-linux doctor
line-linux status
line-linux graphics
line-linux quit
line-linux scale 125
line-linux repair
line-linux repair --fonts
line-linux repair --graphics
line-linux repair --signatures
line-linux repair --native
line-linux desktop-cleanup --dry-run
line-linux desktop-cleanup
line-linux winecfg
line-linux update
```

`quit` ปิด LINE ใน prefix นี้ และหยุด process ให้ถ้าไม่ยอมปิดภายใน 15 วินาที ส่วน `scale 125` (หรือ `scale 1.25`) ขยาย UI ของ LINE ดูค่าปัจจุบันด้วย `scale --status` และกลับเป็น 100% ด้วย `scale --reset`

### เมื่อเปลี่ยน Wine build

Wine คนละ build แม้เลขเวอร์ชันเดียวกัน จะเขียนทับ DLL ที่เซ็นไว้ใน prefix ตอนนี้ `launch` จะตรวจเจอ แล้วอัปเดต prefix และเซ็น DLL ใหม่ก่อนเปิด LINE การเปิดครั้งแรกหลังเปลี่ยนจะใช้เวลาเพิ่ม 1–2 นาที

### เปิดโฟลเดอร์ด้วย File Manager ของ Linux

คำสั่ง `explorer.exe` ที่ไม่มี path จะส่งไปยัง `xdg-open` ของระบบ เพื่อเปิด Dolphin ตามค่า default ของ KDE ส่วนคำสั่ง Wine virtual desktop/factory ยังคงใช้ Wine Explorer ตามเดิม

### จัดการ Launcher LINE ที่ซ้ำกัน

Wine อาจสร้างเมนูจาก Windows Start Menu ซ้ำใน `~/.local/share/applications/wine/` ได้ helper จะปิด `winemenubuilder.exe` ทั้งผ่าน environment และ registry เฉพาะ prefix ของตัวเอง และลบเฉพาะ Shortcut ที่ผูกกับ prefix นี้ โดยเก็บ `Liney`, `line-desktop` และ Wine prefix อื่นไว้

```bash
line-linux desktop-cleanup --dry-run
line-linux desktop-cleanup
```

คำสั่ง cleanup จะถูกรันให้อัตโนมัติเมื่อเปิด LINE, ติดตั้ง, update หรือ full repair ด้วย

### ติดตั้งผ่าน Nix / NixOS

flake มี Wine Staging, Windows shims, portal file dialog helper, shadow helper, Twemoji, ฟอนต์ และ Mesa/libglvnd สำหรับเครื่องที่ไม่ใช่ NixOS ให้พร้อม และ Wine ที่ build จาก flake มีแพตช์ KWin multi-monitor ติดมาด้วย ทำให้ maximize LINE บนจอ secondary แล้วหน้าต่างไม่เด้งไปจอหลัก:

```bash
nix profile install github:Namnarak/line-linux-helper
line-linux install
```

หรือลองโดยไม่ติดตั้ง:

```bash
nix run github:Namnarak/line-linux-helper -- --version
```

บน NixOS ใช้ `line-linux-helper.nixosModules.default` จาก flake ได้ และไม่ต้องแก้ package database ของเครื่อง

## Runtime และ Graphics

เวอร์ชันนี้ใช้ Wine Staging 11.23 แบบ amd64-wow64 และโปรไฟล์ X11/XWayland + WineD3D/OpenGL เป็นค่าเริ่มต้น ส่วน native Wine Wayland เปิดใช้แบบทดลองได้ด้วย `line-linux launch --wayland` (จะล้าง `DISPLAY`, ส่ง `WAYLAND_DISPLAY` ให้ Wine และข้าม X11 shadow helper) และยังไม่เปิด DXVK

แพ็กเกจ Nix ใช้แพตช์ Wine ใน `patches/` (LGPL-2.1-or-later) เพื่อแก้การ maximize/restore บนจอ secondary และปัญหา drag กับ KWin: `wine-11.23-ptmaxposition.patch` + `wine-11.23-kwin-drag.patch` (ดัดแปลงจาก `edemir206/wine-kwin-multimonitor-fix` รวมถึงการลากหน้าต่างที่ maximize ออกมา) และ `wine-11.23-window-placement.patch` (แก้การแปลงพิกัด multi-monitor ของ `SetWindowPlacement` ใน Wine 11.23) ส่วนตัวติดตั้งแบบไม่ใช้ Nix ยังใช้ Kron4ek runner ที่ยังไม่มีแพตช์เหล่านี้

หากมี nixGL wrapper (`nixglhost`, `nixGL*`) ใน PATH บนเครื่องที่ไม่ใช่ NixOS ตัว launcher จะรัน Wine ผ่าน wrapper นั้นเพื่อใช้ OpenGL ของ driver ที่เหมาะสม ถ้าต้องการปิดให้ใช้ `line-linux launch --no-nixgl` ส่วนแพ็กเกจ Nix จะใช้ Mesa/libglvnd ที่ build มาจาก Nix บนเครื่องที่ไม่ใช่ NixOS และใช้ `/run/opengl-driver` บน NixOS

ตรวจ Graphics:

```bash
line-linux graphics
```

ซ่อมแยกส่วน:

```bash
line-linux repair --fonts
line-linux repair --graphics
line-linux repair --signatures
line-linux repair --native
```

ก่อนย้าย prefix จาก runtime เดิม ให้ปิด LINE ก่อน ระบบจะไม่ย้าย prefix หากตรวจพบว่า LINE ยังทำงานอยู่ จากนั้น helper จะสร้าง backup แบบบีบอัดและตรวจสอบ archive ใน `~/.cache/line-linux-helper/` หาก `wineboot -u` ล้มเหลว helper จะพยายาม restore prefix เดิม และเก็บ backup ไว้หลัง migration สำเร็จ

## มันแก้อะไร?

LINE Desktop รุ่นใหม่บางรุ่นตรวจ signature ของ system DLL แล้ว Wine อาจโดน:

```text
File: C:\windows\system32\CRYPT32.dll
Reason: NO_SIGNATURE
```

helper จะสร้าง Wine prefix แยกสำหรับ LINE โดยเฉพาะ แล้วใส่ Authenticode self-signature ให้ DLL ของ Wine ภายใน prefix นั้น

Certificate ที่สร้างขึ้น **เป็น self-signed certificate ที่เครื่องผู้ใช้สร้างเอง ไม่ได้ออกโดย Microsoft** ถึงแม้ metadata ของ certificate จะตั้งให้เข้ากับ workaround ปัจจุบันก็ตาม

## รองรับค่ายไหน?

มี auto dependency path สำหรับ:

- Arch Linux / CachyOS / Manjaro / EndeavourOS
- Debian / Ubuntu / Linux Mint / Pop!_OS
- Fedora / Nobara
- openSUSE Tumbleweed / Leap

Distro อื่นสามารถใช้ได้ถ้ามี dependency ครบ แล้วรัน:

```bash
./install.sh --no-packages
```

ระบบ immutable/OSTree จะไม่ถูกสคริปต์แก้ package database ให้อัตโนมัติ

## ตรวจสอบก่อนติดตั้ง

```bash
./install.sh --dry-run
```

## ซ่อมหลัง Wine update

ถ้า `NO_SIGNATURE` กลับมา:

```bash
line-linux repair
```

## ถอนการติดตั้ง

```bash
line-linux uninstall
```

จะลบ runtime และ integration ของ helper แต่ **เก็บ LINE Wine prefix และข้อมูลผู้ใช้ไว้** ที่:

```text
~/.local/share/line-linux-helper/prefix
```

ไม่แตะ Wine prefix อื่นของเครื่อง

## Disclaimer สั้นสำหรับแชร์โพสต์

> LINE Linux Helper เป็น community compatibility/setup helper ที่ไม่เป็นทางการ ไม่ได้เป็นผลิตภัณฑ์หรือ installer ของ LINE/LY Corporation และไม่มีการ bundle, mirror, decode, decompile, reverse-engineer หรือ patch ตัว LINE โปรแกรมจะดาวน์โหลด LINE Windows Installer จาก CDN ทางการของ LINE โดยตรงขณะติดตั้ง ส่วน workaround ทั้งหมดทำเฉพาะใน Wine prefix แยกของผู้ใช้


## แก้ฟอนต์/การเรนเดอร์ตัวอักษร

ถ้า LINE เปิดได้แต่ตัวอักษรบาง แตก หรือภาษาไทย fallback ไม่สวย ให้รัน:

```bash
line-linux repair --fonts
```

คำสั่งนี้ตั้งค่า RGB font smoothing, gamma 1400 และใช้ Noto Sans / Noto Sans Thai เป็น fallback โดยไม่เก็บหรือแจกไฟล์ฟอนต์ไว้ใน repository และไม่แตะสเกล UI ที่ตั้งไว้ด้วย `line-linux scale`

ถ้าต้องการใช้ฟอนต์ LINE Seed Sans TH ของ LINE เป็นฟอนต์หน้าจอ ให้รัน:

```bash
line-linux repair --fonts --ui-font line-seed
```

helper จะดาวน์โหลดฟอนต์จาก seed.line.me ตรวจ SHA-256 แล้วติดตั้งไว้ใน Wine prefix ของ LINE เท่านั้น ถ้าต้องการกลับไปใช้ Noto Sans ให้ใช้ `--ui-font noto`

อีโมจิสีใช้ฟอนต์ Twemoji Mozilla helper ดาวน์โหลดจาก GitHub release ของ Mozilla ตรวจ SHA-256 แล้วเติมเส้นขอบให้อีโมจิด้วย fontTools และ build `dwrite.dll` ตัวเล็กจาก `src/dwrite-colorfix.c` ให้ LINE ใช้ ต้องมี python3 ที่มี fontTools และ MinGW-w64 หรือ Zig ถ้าไม่มีแต่มี `uv` helper จะดาวน์โหลด wheel ของ fontTools และ Zig จาก PyPI แล้วตรวจ SHA-256 ที่ pin ไว้ก่อนใช้ ถ้าไม่มีเลย การติดตั้งจะทำต่อโดยไม่มีอีโมจิสี ดูสถานะได้ด้วย `line-linux doctor`

ถ้าเปิดรูปหรือวิดีโอไม่ได้ หรือหน้าต่างดูรูปหรือหน้าต่างสายเรียกเข้าเป็นสีขาว ให้รัน `line-linux repair --graphics` แล้วเปิด LINE ใหม่ ถ้าใช้ LINE 26.7 ขึ้นไปแล้วรูปยังไม่เปิด ให้ปิด LINE แล้วรัน `line-linux repair --fonts` ด้วย เพราะ `dwrite.dll` ตัวเดียวกับอีโมจิสีเป็นตัวแก้ปัญหานี้

ถ้ามีไฟล์ `ชื่อรูป.jpg:Zone.Identifier` โผล่มาคู่กับรูปที่ดาวน์โหลด ให้ปิด LINE แล้วรัน `line-linux repair --fonts` หลังจากนั้นจะไม่มีไฟล์ใหม่เพิ่ม ส่วนไฟล์เดิมลบทิ้งได้

## เปิด LINE แล้วไม่มีหน้าต่างขึ้น

Wine ต้องใช้คุกกี้ `XAUTHORITY` ของ XWayland เพื่อสร้างหน้าต่าง หากตัวเรียกไม่ได้ส่งตัวแปรนี้มา helper จะค้นหาจาก `systemctl --user show-environment`, `/run/user/<uid>/xauth_*` หรือ `~/.Xauthority` แล้วส่งต่อให้ Wine, บริการ LINE ที่แยกออกมา และ shadow service โดยอัตโนมัติ หากยังพบข้อความ `Authorization required` หรือ `nodrv_CreateWindow` ให้ตรวจว่าทั้ง `DISPLAY` และ `XAUTHORITY` ถูกส่งเข้า user manager ด้วย `systemctl --user show-environment | grep -E '^(DISPLAY|XAUTHORITY)='` แล้วเปิด LINE ใหม่ด้วย `line-linux launch`

## อักขระพิเศษหรืออีโมจิใหม่ขึ้นเป็นกล่อง

helper จะสร้างฟอนต์ `LineFallback.ttf` จาก DejaVu Sans + Noto Javanese/Tibetan และสคริปต์ตกแต่งอื่น ๆ และรวมอีโมจิใหม่จาก Noto Emoji เข้ากับ Twemoji หากยังเห็นเป็นกล่องหรือเพิ่งอัปเกรด ให้รัน:

```bash
line-linux repair --fonts
```

ต้องมี `DejaVu Sans`, ฟอนต์ Noto script (เช่น Noto Javanese/Tibetan) และ `python3` ที่มี `fontTools` (helper ใช้ `uv` ดาวน์โหลด wheel ที่ pin ไว้ได้) แล้วเปิด LINE ใหม่ อีโมจิเก่ายังเป็นสี ส่วนอีโมจิใหม่ที่มาจาก Noto Emoji จะเป็นสีขาวดำจนกว่า Twemoji จะมีสีให้

## หน้าต่างเลือกไฟล์, file manager และการพิมพ์ไทย

ส่วนนี้ port มาจาก [Premkub06/line-desktop-nix](https://github.com/Premkub06/line-desktop-nix) ดูรายละเอียดสิทธิ์ที่ [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md)

- หน้าต่าง Attach / Save As ใช้ตัวเลือกไฟล์ของ Linux แทนหน้าต่างของ Wine ผ่าน `line_filedlg.dll` และ XDG Desktop Portal (`kdialog`/`zenity` เป็นตัวสำรอง)
- การเปิดไฟล์หรือโฟลเดอร์ใช้ file manager และแอปเริ่มต้นของเครื่องผ่าน `explorer.exe` shim และ `line-xdg-open.sh`
- ตรวจหา `fcitx5` หรือ `IBus` ที่ทำงานอยู่แล้วส่ง `XMODIFIERS`, `GTK_IM_MODULE`, `QT_IM_MODULE`, `SDL_IM_MODULE` ไปให้ LINE โดยอัตโนมัติ

ต้องมี development header ของ `libdbus-1` และคอมไพเลอร์ MinGW-w64 หรือ Zig ถ้ายังไม่มี ให้รัน `line-linux repair --native` หลังติดตั้งเครื่องมือแล้วเปิด LINE ใหม่ ถ้าขาดเครื่องมือ helper จะข้ามส่วนนี้และ LINE ยังใช้งานได้ด้วยหน้าต่างของ Wine ตามเดิม

## หน้าต่าง Sign-in ไม่ถูกดึงไปแบ่งจอ

shadow helper ล็อกขนาดหน้าต่าง Sign-in เล็ก ๆ ของ LINE ไว้ ลากไปชนขอบจอแล้วจะไม่ถูก tile หรือ maximize ระบบจำหน้าต่างนี้จากขนาด จึงใช้ได้เฉพาะ UI scale 100%

## Shadow Fix บน Wayland

ใน KDE Plasma Wayland helper จะใช้ **XWayland XCB backend** เมื่อมีตัวแปร `DISPLAY` ให้ใช้งาน โดยจัดการได้เฉพาะหน้าต่าง LINE ที่ทำงานผ่าน XWayland/X11 และสร้าง Shadow เป็นหน้าต่าง X11 แยกเท่านั้น ไม่สามารถควบคุม native Wayland surface หรือเงาที่ Compositor วาดภายในได้ เพราะ Wayland ไม่มี API มาตรฐานกลางสำหรับแก้เงาของแอปอื่น

ตรวจสอบ service และ log ได้ด้วย:

```bash
systemctl --user status line-linux-shadow.service
journalctl --user -u line-linux-shadow.service -b
```
