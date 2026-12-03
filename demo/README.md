# Docuveil demo

Every file here is synthetic: the person, numbers and institutions are made up, and each file says so. Never demo with real documents.

Regenerate the files with `dataset/.venv/Scripts/python dataset/make_demo_pack.py`.

## Before the demo (about 10 minutes)

1. **Same Wi-Fi.** The PC and the phone must be on the same Wi-Fi. College networks sometimes block devices from reaching each other; a phone hotspot that the PC joins avoids that.
2. **The relay on the PC** starts by itself when the PC app shows the pairing code (a minimised window; leave it open). To start it by hand: `powershell -ExecutionPolicy Bypass -File scripts\start-relay.ps1`. If Windows asks whether Python may use the network, allow it on private networks.
3. **Open the Windows app** and set a PIN.
4. **On the PC:** go to Settings → Devices and sync → **Use this computer as the relay**. It should say "Relay found".
5. **Link the phone:** on the PC, go to Add a device; on the phone, go to Devices and sync → Add a device → Scan it with the camera. Both screens should show the same pairing check code.
6. **Copy this `demo` folder to the phone**, for example by USB or a cloud drive.

## The demo, in order

| # | Show | Do | What appears |
|---|---|---|---|
| 1 | Reading a paper | PC: Add → Marksheet → a file → `1_marksheet_original.pdf` → save | Fields read from the PDF; saved as the original |
| 2 | **Tamper detection** (main contribution) | PC: Add → Marksheet → `2_marksheet_edited.pdf` → choose "Copy of Marksheet" → save | "Something changed": CGPA 8.74 to 9.40, "This looks like tampering" |
| 3 | Harmless re-scan | PC: Check a file → Marksheet → `3_marksheet_rescan.jpg` | "Matches your original"; formatting noise ignored |
| 4 | Automatic watching | Open `1_marksheet_original.pdf`'s folder; replace the file with a copy of `2_marksheet_edited.pdf` under the same name | Within seconds: a changed copy and an alert, with nothing pressed |
| 5 | **Consistency audit** (second contribution) | PC: add `4_aadhaar.pdf` (Aadhaar), `5_pan.pdf` (PAN), `6_marksheet_wrong_dob.pdf` (marksheet), `7_certificate_spelling.pdf` (certificate); open Check | Date of birth: needs fixing on the marksheet. Surname Verma/Varma: worth a look. "R." and "Rajesh": fine |
| 6 | **Private cross-device sync** | Phone: Add → Marksheet → `2_marksheet_edited.pdf` as a new paper. Wait up to 30 seconds | Both devices: "A copy differs on another device … differs in: CGPA". The relay holds only random-looking tags |
| 7 | Reminders | Add `8_insurance_expiring.pdf` as an insurance policy | A renewal reminder in Alerts, Renewals and the system notifications |
| 8 | Safety check | Check a file → `9_offer_letter_with_macro.docm` | "This Office file contains a macro" |
| 9 | Photo capture | Phone: Add → Scan with the camera → photograph a demo file on the PC screen | Fields read from the photo |
| 10 | Backup | Settings → Backup and restore → Make a backup | A recovery code to write down, and an encrypted file |
| 11 | **Fully automatic** | Copy `4_aadhaar.pdf`, then `2_marksheet_edited.pdf`, into the PC's Downloads folder (or download them) with the app open. Nothing else | Within about 5 s each: a notification ("New paper filed", "Copy checked: looks tampered"); Settings → Automatic checks lists what was found. On the phone, allow "All files access" there first |

## If something goes wrong

- **"Could not reach the relay":** check the relay window is still open and the phone is on the same Wi-Fi, then press Use this computer as the relay again and re-scan the pairing code.
- **The scan does not link:** turn the PC screen brightness up and hold the phone 15 to 30 cm away.
- **Step 6 shows nothing:** both devices must have a marksheet with the same seat number, which the demo files do. Press "Check my devices now" on either device.

## What to say honestly

- These are synthetic documents with our own layouts; accuracy on real scans is not measured yet.
- The relay runs on this PC for the demo; a hosted relay is planned.
- About a quarter of harmless re-scans ask the owner to look ("review"), by design: the system prefers asking to missing an edit.
