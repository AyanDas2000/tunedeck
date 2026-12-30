# Tribit XSound Go measurement, 2026-12-29

8 s sweep through the speaker at 43% Mac volume, recorded by the MacBook Air microphone from one position.

**Can it be trusted?** A sweep 10 dB quieter read 10 dB lower within about 0.6 dB from 157 Hz to 5 kHz, and a repeat matched within 0.4 dB.
Below about 130 Hz the louder sweep gained only 7-8 dB of 10: the bass is already near its limit, so big 80 Hz boosts add little when loud.

**Limits:** the Mac microphone delivered nothing above 8 kHz that day, whatever recorded it, so 9 kHz and 13 kHz are unmeasured.
The microphone's own colour and the room are included. Profiles therefore correct only about half of each error.

**Result, 250 Hz to 6.3 kHz (loudest to quietest third octave):** flat EQ 9.5 dB, first Balanced 9.6 dB, new Balanced 6.3 dB.

Columns: `flat3` flat EQ, `balanced` first guess, `bal4` new Balanced, `punch4` new Punch.

```
flat3.wav delay 1.46 s peak level 0.382
balanced.wav delay 1.01 s peak level 0.360
bal4.wav delay 1.02 s peak level 0.371
punch4.wav delay 1.46 s peak level 0.509
   Hz     flat3   snrbalanced   snr    bal4   snr  punch4   snr   balanced-flat3    bal4-flat3  punch4-flat3
    62    -30.3    25   -24.8    31   -25.0    30   -21.1    34              5.5           5.3           9.2
    79     -3.9    37    -1.7    39    -1.7    39    -1.4    39              2.2           2.2           2.5
    99      1.1    43     2.5    44     3.2    45     4.8    46              1.4           2.1           3.7
   125     -1.2    52     0.2    54     1.3    55     4.1    57              1.4           2.4           5.2
   157      0.0    49     2.7    52     2.0    51     5.3    54              2.7           2.0           5.3
   198      1.9    36     2.4    37     3.1    37     4.9    39              0.5           1.2           3.0
   250      4.6    45     3.8    44     3.5    44     4.5    45             -0.7          -1.1          -0.1
   315      4.0    44     4.3    44     2.3    42     2.0    42              0.3          -1.7          -2.0
   397      1.1    60     1.9    61     0.3    59    -0.4    58              0.8          -0.9          -1.5
   500      3.8    64     0.1    61     1.9    63     1.5    62             -3.7          -1.9          -2.3
   630      4.1    67     0.4    64     3.4    67     2.8    66             -3.7          -0.7          -1.3
   794     -2.1    61    -1.6    61    -1.2    61    -1.3    61              0.4           0.9           0.7
  1000     -0.8    66    -2.2    65    -1.2    66    -1.0    66             -1.3          -0.4          -0.2
  1260     -4.0    62    -4.5    62    -1.4    65    -1.2    65             -0.5           2.7           2.8
  1587     -4.9    64    -5.3    63    -2.7    66    -2.3    66             -0.4           2.2           2.6
  2000     -2.5    70    -1.8    71    -2.6    70    -1.8    71              0.7          -0.1           0.7
  2520      1.3    72     2.6    73     2.3    73     3.1    73              1.3           1.0           1.8
  3175      3.2    76     3.5    76     3.6    76     4.4    77              0.3           0.4           1.3
  4000     -0.2    74     0.3    74     1.1    75     1.4    75              0.5           1.4           1.7
  5040     -4.4    72    -4.3    72    -1.0    75    -1.5    75              0.1           3.4           2.9
  6350     -1.3    67    -0.8    68     1.2    70     1.6    70              0.5           2.5           2.9
  8000    -22.9    65   -22.4    65   -19.7    68   -22.3    65              0.5           3.3           0.6
 10079    -61.9    29   -63.3    28   -56.6    35   -56.8    34             -1.4           5.4           5.1
 12699    -64.2    26   -69.1    21   -60.6    30   -59.7    31             -4.9           3.7           4.6
 16000    -66.0    18   -72.9    11   -63.3    21   -61.8    23             -7.0           2.7           4.2
```

Repeat it from this folder (quit Tunedeck first, choose the EQ, then):

```
python3 tone.py tone.wav -16
uv run --with sounddevice --with numpy python record.py noise.wav 3
uv run --with sounddevice --with numpy python record.py flat.wav 0 tone.wav "Tribit XSound Go"
python3 analyse.py tone.wav noise.wav flat.wav
```

## Dance and Concert, same day

`concert` and `d6tone` (Dance) against `flat5`; `d6tonel` is Dance with the sweep 8 dB louder. Bass below 100 Hz gains far less than 8 dB
when louder, so Dance puts its boost at 150 Hz and keeps 80 Hz low.

```
flat5.wav delay 0.99 s peak level 0.353
concert.wav delay 1.47 s peak level 0.330
d6tone.wav delay 1.47 s peak level 0.463
d6tonel.wav delay 1.03 s peak level 0.971
   Hz     flat5   snr concert   snr  d6tone   snr d6tonel   snr    concert-flat5  d6tone-flat5 d6tonel-flat5
    62    -29.9    25   -23.3    32   -23.2    32   -18.0    37              6.6           6.7          11.9
    79     -3.7    37    -0.6    40    -1.3    39    -0.3    40              3.1           2.5           3.4
    99      1.3    43     3.5    45     4.1    45     7.8    49              2.2           2.9           6.6
   125     -0.6    53     2.0    55     4.5    58     9.9    63              2.6           5.1          10.5
   157      0.2    49     3.8    53     7.3    56    12.1    61              3.5           7.0          11.9
   198      2.1    36     3.8    38     6.3    40    11.4    45              1.6           4.1           9.2
   250      4.1    44     3.4    43     4.3    44    11.5    52             -0.7           0.2           7.4
   315      4.0    44     1.8    42     2.3    42    10.1    50             -2.2          -1.7           6.1
   397      1.8    60     0.2    59     0.6    59     8.2    67             -1.7          -1.3           6.4
   500      2.0    63     1.0    62     0.8    61     8.7    69             -1.0          -1.1           6.7
   630      3.0    66     1.8    65     0.0    63     7.8    71             -1.3          -3.0           4.7
   794      0.2    63    -0.8    62    -2.8    60     4.9    67             -1.0          -3.1           4.6
  1000     -2.8    64    -2.3    65    -2.3    65     5.9    73              0.4           0.5           8.6
  1260     -3.0    63    -2.8    63    -3.0    63     6.2    72              0.2           0.0           9.2
  1587     -4.9    63    -5.4    63    -3.7    65     3.8    72             -0.5           1.2           8.7
  2000     -2.3    70    -4.3    68    -0.7    72     7.7    80             -1.9           1.7          10.1
  2520      1.9    72    -0.6    70     3.7    74    11.3    81             -2.5           1.8           9.4
  3175      3.0    76     1.8    74     4.7    77    12.7    85             -1.2           1.7           9.7
  4000      0.1    74    -0.1    74     2.6    76    10.2    84             -0.1           2.5          10.2
  5040     -4.0    72    -2.7    73     0.3    76     7.7    84              1.3           4.3          11.6
  6350     -1.0    68     0.7    69     2.9    71    10.0    79              1.7           4.0          11.0
  8000    -23.4    64   -20.6    67   -20.0    67   -13.3    74              2.8           3.3          10.0
 10079    -69.4    22   -81.7     9   -64.1    27   -52.8    38            -12.3           5.3          16.6
 12699    -72.2    18   -83.9     6   -67.4    23   -56.1    34            -11.7           4.8          16.0
 16000    -73.4    11   -81.3     3   -69.4    15   -58.4    26             -7.9           4.0          15.1
```

## Wide stereo, 2026-12-29 (Concert, tones at -40 dBFS, off / 10 / 6 / off)
Sides at 1 kHz: +9.9 dB at 10, +5.5 dB at 6. Fades to 0 by about 5 kHz. Centre within 1.6 dB, off runs drift up to about 1.2 dB (99 Hz to 6.3 kHz).
Do not use steady tones: the Mac microphone fades them out by itself. Clicks and sweeps work.
