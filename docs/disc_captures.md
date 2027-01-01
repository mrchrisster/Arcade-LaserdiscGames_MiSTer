# From a raw laserdisc capture to a CHD and a film

How the archive copies (MAME laserdisc CHD) and the films for this core are made from raw disc signals: `.ldf` or `.flac` files, the
output of a Domesday Duplicator. Used for Super Don Quix-ote, Cliff Hanger, Dragon's Lair (1983) and Dragon's Lair Enhanced; so far the
two Dragon's Lair discs have been taken to a CHD. The captures were provided by ArcadeHacker. Neither the captures nor the finished
files are part of this project.

**The rule:** the disc as it is. No noise reduction, sharpening, debanding, scratch painting or colour grading. Only faults of the
reading are repaired, only with material from the same disc or another pressing of it, and every repair is written into a report.

| Step | Tool | Result |
|---|---|---|
| [1. Look at the capture](#1-look-at-the-capture) | checksum, player test | what is on it, what is missing |
| [2. Decode](#2-decode) | ld-decode 7.4.0 | `.tbc`: fields, sound, disc codes |
| [3. Put the parts in order](#3-put-the-parts-in-order) | the disc's picture numbers | list of fields, gaps, disc's own cuts |
| [4. Fill lost signal](#4-fill-lost-signal) | tbc-dropout-correct (tbc-tools 3.3.4) | |
| [5. Colour](#5-colour) | tbc-chroma-decoder | pictures |
| [6. Lay out the fields](#6-lay-out-the-fields-for-mame) | own script | 720x524 YUY2 frames |
| [7. Sound](#7-sound) | own script | 44056 Hz stereo |
| [8. Find the damage](#8-find-the-damage) | `tools/disc_capture/field_scan.py`, eyes | list of bad fields |
| [9. Repair](#9-repair) | twin field or second disc | |
| [10. Make the CHD](#10-make-the-chd) | chdman 0.287 | `.chd` |
| [11. Check it](#11-check-it) | chdman, `chd_numbers.py` | |
| [12. Report](#12-report) | `chd_report.py` | text inside and beside the CHD |

## 1. Look at the capture

- Take a SHA-256 of the capture first. It goes into the report.
- If there is a second recording, or another pressing with the same scenes, keep it at hand: it is the source for repairs.
- Work on copies or read only. A capture is deleted only after step 11 has passed completely.

## 2. Decode

```
ld-decode --NTSC --noEFM --ntsc_audio_rate --ignoreleadout -t 3 capture.ldf part
```

- `--noEFM`: these discs have analog sound only. `--ntsc_audio_rate`: sound at 44056 Hz, exactly 735 samples a field.
  `--ignoreleadout`: go on after a misread code.
- `--V4300D_notch_filter` is not needed: tested 2026-12-31 on Dragon's Lair Enhanced (ld-decode 7.4.0, four pieces), the result is
  byte-identical with and without it. Cliff Hanger was decoded with it; not compared there.
- **Vertical stripes in the yellow Dragon's Lair logo** (about picture 1321) are on the disc: 3.58 MHz, same phase on every line, already in
  the undecoded signal (31 of 255 peak to peak, 27 in the CHD). Chroma settings and 2D/3D make no difference.
- **The stripes do not come from ld-decode** (2027-01-01). Raw capture demodulated separately (band-pass, Hilbert, phase difference,
  de-emphasis), pictures 1326 to 1350: the same ripple at the same places and the same size (10 to 11 IRE, agreement 0.996 to 0.998).
  In the stripes the composite signal ends at about 110 IRE (99%: 110, highest 113); the FM frequency itself is not flat there.
  Why the ripple is on the disc is not known. MAME's disc shows it at the same phase in most scenes, but is credited to the
  ld-decode team too, so it proves less. The player and capture hardware were not ruled out by this test.
- **The older Daphne film has no stripes** (`dls*.vob.m2v`, by its names and cuts a rip of the 2002 DVD; measured 2027-01-01): at picture 8546,
  the same picture on both, 0.6 IRE against 6.7 on the 1983 disc; its logo is clean too. It is another transfer of the animation, so this
  shows that the artwork has no stripes, not where the disc got them. No Dragon's Lair MPEG-2 film known to come from a disc
  without ld-decode was found in our archive.
- **`ntsc1d` is no way out for the logo** (test clip 2027-01-01, pictures 1240 to 1440): the vertical stripes go, but the yellow gets horizontal
  green/yellow lines, fine edges get coloured fringes, detail at 2 to 3 MHz drops to about 30%, and colour flicker doubles.
- **MAME's `dlair.chd`** (SHA1 as in MAME's source) compared 2026-12-31: same logo stripes, weaker (10 against 25); about a third of our detail
  at 2.5-3.3 MHz, 58% of the colour of our 1983 disc, less noise. Its scene changes always fall on whole frames, up to one field earlier than
  on our two discs, which agree with each other at all 61 changes checked.
- **Other discs** (36 pictures each, 2027-01-01): stripes only on the Dragon's Lair discs (1983, Enhanced, MAME's), only where the picture is both
  bright and strongly coloured. Clean in such areas: Space Ace, Marbella Vice, Cobra Command, Esh, Road Blaster, Inter Stellar (few such areas).
  Too few such areas to tell: Super Don Quix-ote, Cube Quest, Time Traveler.
- **Stripe filter** (`tools/disc_capture/stripe_filter.py`, 2027-01-01): one fixed rule for every field. It starts at 95 IRE brightness plus colour
  amplitude and is fully on at 110. Ripple strength and phase are measured from those bright samples only (about 33 samples x 7 field lines) and
  subtracted from them. Specks, and anything stronger than 11 to 14 IRE amplitude, stay: the first version also caught dropout lines and edges.
  Flat areas at 110 to 125 IRE with more than 3 IRE of ripple: 43.84% before, 0.02% after; below 95 IRE practically nothing changes.
  Used for "Dragon's Lair Enhanced (No Stripes).chd", made from the finished CHD: sound, colour, hidden lines and picture numbers byte-identical.
- **`tbc-dropout-correct --input-json` can lose a field** (2027-01-01): with it, 2 of 12 parts came out of `ntsc3d` with a field slipped (part 0 near
  the start, part 3 at the missing picture 14523), though the number of pictures was right in one of them. Without it, with the `.db` and `.json`
  next to the `.tbc`, both were right. Always compare the halves of pictures from every part with a known good film before encoding.
- **In parts:** a whole side takes long, so it is cut into 12 parts with some overlap, four at a time. A piece cut out of the FLAC data
  needs the file's own header in front and must be packed again (level 0 is enough); cut without packing again it gives no pictures.
- The drives are the limit, not the processor: put the pieces on an SSD and the results on another drive than the capture.
- If the first part fails, start it a little later: the signal before the programme is noise.

## 3. Put the parts in order

Every film picture carries its number in lines 17 and 18. Use these numbers, never a count of the fields: discs and captures have lost
and repeated fields, and one picture off shows a wrong scene for a moment after a jump.

- Find the same numbers in the overlap of two parts, and join there. All of them must give the same distance.
- Correct misread numbers from their neighbours.
- Compare the whole disc with the expected rhythm (film material: 2.5 fields a picture, 3 and 2 in turn). Each difference is one of:

| Found | Meaning | What to do |
|---|---|---|
| a field or two missing | the capture lost them | repair (step 9), so that the timing is right again |
| a picture that lasts longer, on every copy | a cut on the disc itself | leave it, name it in the report |
| numbers and film pictures one field apart | made that way | leave it, name it in the report |

## 4. Fill lost signal

`tbc-dropout-correct` fills the spots the decoder marked as lost from neighbouring lines or fields. Count the marked samples per field
before; the worst fields are looked at in step 8. **A field with a low count can still be badly damaged**, see there.

## 5. Colour

`tbc-chroma-decoder` with the 3D filter: `-f ntsc3d --chroma-gain G --chroma-phase=P -p y4m`. The black level is set in the `.tbc.db` or
`.tbc.json` (`black_16b_ire`). One setting for the whole disc, measured on the reference signal (VIRS) in the hidden lines or on the
disc's colour bars, at several places. Never scene by scene.

| Disc | Black level | Chroma gain | Phase |
|---|---|---|---|
| Super Don Quix-ote | 15980 | about 1.4 to 1.5 | -4.5 |
| Cliff Hanger | 19120 (7.5 IRE) | 1.40 | 0 |
| Dragon's Lair (1983) | 19120 | 1.50 | -5 |
| Dragon's Lair Enhanced | 19120 | 1.27 | -6 |

## 6. Lay out the fields for MAME

One frame of the `.avi` is two fields woven together: 720x524, 4:2:2 (YUY2), 30000/1001 frames a second, first field on even rows.

- Row r of a field is NTSC line r. Decode from the first line (`--ffll 1 --lfll 259 --ffrl 1 --lfrl 525`) and shift accordingly.
- Width: 764 samples of the decoder's picture (dots 132 to 895 of 910), scaled to 720 with a windowed sinc. Lines are not touched.
- **Lines 11, 16, 17 and 18** come straight from the decoded signal, brightness only (colour 128). They hold the white flag and the
  picture numbers; without them a CHD is useless for a game. The other hidden lines are black.
- All fields stay in disc order with the disc's rhythm. Fields are not combined into film pictures here.
- 8 bits a sample is what the format holds; the decoder works with 16.

## 7. Sound

- Both disc channels, 44056 Hz, 16 bit, level unchanged. One frame is exactly 1470 samples; check the total.
- Take it from the same parts and the same joins as the pictures, including the length of the disc's own cuts.
- **Jolts** (a loud step for one field where the capture jumped): subtract the wrong level, keep the sound underneath.
- **Clicks** of up to about 3 ms: a straight line across. Nothing else is smoothed.

## 8. Find the damage

The decoder's own damage count is not enough. On Dragon's Lair Enhanced one field had lost the colour of its lower half with only 628 of
239,330 samples marked.

```
python tools/disc_capture/field_scan.py disc.avi --sheet found.png
```

Every film picture lasts at least two fields, so each field must look like the one before or after it. The script lists those that look
like neither. On the two Dragon's Lair discs, intact fields reached about 12 points, two large faults 46 and 48, and a third 18.
Look at every candidate: real single-field pictures at cuts are among them. Also look at the fields around every loss from step 3.

Limits: a fault that covers all fields of a film picture is not found, and it does not work for video material.

## 9. Repair

In this order of preference:

1. **The twin field.** In a picture of three fields, the first and the third are the same half of the same picture. Copy the good one.
   Keep the damaged field's own hidden lines, so that the numbers stay as read.
2. **Another recording or pressing.** Take the same picture by its number. Measure the sideways offset (Dragon's Lair: 7.5 dots between
   the two discs), match brightness and colour to the frames just before, replace whole frames, and look at both seams.
3. **Leave it** and name it in the report.

Do not repair in bulk without looking. A test that corrected thin colour strips at the top edge of 111 fields automatically made at least one
worse; those strips are left as they are.

Used so far: 1983 disc, five frames at pictures 27868 to 27870 (torn, two fields missing) from the Enhanced disc. Enhanced disc, frames
34977, 36554 and 45776 from their twin fields, and one lost field at picture 14523.

## 10. Make the CHD

```
chdman createld -i disc.avi -o disc.chd -np 6
```

Uncompressed `.avi` in (about 760 KB a frame), CHD version 5 with codec `avhu` out, a bit under half the size, lossless.

## 11. Check it

All of these, on the finished file:

- `chdman verify -i disc.chd`
- `python tools/disc_capture/chd_numbers.py disc.chd --film`: every picture number there, in order, in its place. This is chdman's own
  reading of the hidden lines, as MAME will see them.
- `chdman extractld -i disc.chd -o back.avi`, then compare a checksum of all pictures, and the sound, with the input. chdman fills up its
  last block, so a few samples more at the very end are normal.
- Look at the repaired places and the disc's own cuts in the unpacked file.
- After copying it to another drive, compare the SHA-256.

These tests prove that nothing was lost on the way into the CHD. They say nothing about damage in the picture; that is step 8.
None of our CHDs has been played in MAME yet.

## 12. Report

A plain text with: source file, size and SHA-256; contents and format; every tool with version and settings; every repair with field or
picture numbers; findings that were left alone; the results of step 11; what was not tested; who made it and who provided the capture.

```
python tools/disc_capture/chd_report.py disc.chd report.txt
```

puts it into the CHD without changing its checksum. The same text is stored beside the file.

## The film for this core

The core plays MPEG-2, so a second version is made from the same decoded disc:

- **Film material** (Dragon's Lair, 23.976 fps): for each picture number, weave its best two fields into one picture. Check that pair for
  damage too. **Video material** (Super Don Quix-ote, 29.97 fps): each frame as it is.
- 720x480, 4:2:0, two passes, closed groups of pictures. For Dragon's Lair Enhanced:

```
-c:v mpeg2video -b:v 14000k -maxrate 15000k -bufsize 1835008 -g 12 -bf 2 -sc_threshold 1000000000
-flags +cgop -dc 10 -non_linear_quant 1 -intra_vlc 1 -qmin 1 -qmax 28
```

- Sound: Ogg Vorbis, 44.1 kHz, converted from the disc's 44056 Hz, so that its length does not change.
- The frame file names the disc picture the film starts with. Super Don Quix-ote's film starts at disc picture 3600.
- 14 Mbit/s plays on a MiSTer from the SD card. The packed game must stay under 4 GB.

A film with the disc's own numbers also shows where the player's jumps really land: see [`ldv1000_multi_jump.md`](ldv1000_multi_jump.md).
