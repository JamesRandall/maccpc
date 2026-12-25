10 ' Two voices, after the opening of J. S. Bach's Invention in C
20 ' Written for MacCPC. Each beat is two strings of notes, one for each
30 ' voice: a letter (small is an octave up), # for sharp, then its length
40 ' in semiquavers. r is a rest, and + or - moves the notes that follow
50 ' up or down an octave.
60 MODE 1:INK 0,0:INK 1,26:INK 2,24:INK 3,20:BORDER 0
70 DEFINT a-z:DIM base(2),left(2),ink.of(2)
80 ENV 1,1,0,4,12,-1,6:tempo=15
90 names$="C D EF G A Bc d ef g a b"
100 PEN 1:LOCATE 5,1:PRINT "Invention in C, after J. S. Bach"
110 FOR i=0 TO 4:PLOT 0,60+i*70,1:DRAW 639,60+i*70:NEXT
120 ink.of(1)=2:ink.of(2)=3
130 RESTORE:base(1)=0:base(2)=-24:left(1)=0:left(2)=0
140 READ beats
150 FOR beat=1 TO beats
160 FOR v=1 TO 2
170 READ n$:i=1
180 WHILE i<=LEN(n$)
190 c$=MID$(n$,i,1):i=i+1
200 IF c$="+" THEN base(v)=base(v)+12:GOTO 290
210 IF c$="-" THEN base(v)=base(v)-12:GOTO 290
220 s=INSTR(names$,c$)-1+base(v)
230 IF MID$(n$,i,1)="#" THEN s=s+1:i=i+1
240 l=VAL(MID$(n$,i,1)):i=i+1
250 IF c$="r" THEN SOUND v,0,l*tempo,0:GOTO 280
260 SOUND v,ROUND(62500/(261.626*2^(s/12))),l*tempo,13,1
270 y=200+s*5:FOR k=0 TO 6 STEP 2:PLOT left(v)*6,y+k,ink.of(v):DRAW left(v)*6+l*6-3,y+k:NEXT
280 left(v)=left(v)+l
290 WEND
300 NEXT v,beat
310 WHILE SQ(1)>127 OR SQ(2)>127:WEND
320 PEN 1:LOCATE 9,25:PRINT "Press a key to hear it again";
330 WHILE INKEY$="":WEND:RUN
1000 DATA 25
1010 DATA "r1C1D1E1","r4", "F1D1E1C1","r4", "G2c2","r1C1D1E1", "B2c2","F1D1E1C1"
1020 DATA "d1G1A1B1","G2-G2+", "c1A1B1G1","r4", "d2g2","r1G1A1B1", "f2g2","c1A1B1G1"
1030 DATA "e1a1g1f1","c2B2", "e1g1f1a1","c2d2", "g1f1e1d1","e2G2", "c1e1d1f1","A2B2"
1040 DATA "e1d1c1B1","c2E2", "A1c1B1d1","F#2G2", "c1B1A1G1","A2B2", "F#1A1G1B1","c4"
1050 DATA "A2D2","r1D1E1F#1", "c3d1","G1E1F#1D1", "B1A1G1F#1","G2-B2+", "E1G1F#1A1","C2D2"
1060 DATA "G1B1A1c1","E2F#2", "B1d1c1e1","G2E2", "d2B2","-B3+C1", "A3G1","D2-D2"
1070 DATA "G4","G4"
