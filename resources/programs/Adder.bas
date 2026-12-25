10 ' Adder: eat the apples, and not yourself
20 ' Cursor keys or a joystick. Written for MacCPC.
30 DEFINT a-z:DIM b(41,25),sx(1000),sy(1000)
40 MODE 1:INK 0,1:INK 1,24:INK 2,18:INK 3,6:BORDER 1
50 SYMBOL AFTER 240
60 SYMBOL 240,60,126,255,255,255,255,126,60
70 SYMBOL 241,8,16,60,126,126,126,60,0
80 SYMBOL 242,255,129,189,165,165,189,129,255
90 best=0:ENV 1,10,-1,2
100 ' --- a new game
110 CLS:ERASE b:DIM b(41,25)
120 PEN 1:FOR x=1 TO 40:LOCATE x,2:PRINT CHR$(242);:LOCATE x,24:PRINT CHR$(242);:b(x,2)=1:b(x,24)=1:NEXT
130 FOR y=3 TO 23:LOCATE 1,y:PRINT CHR$(242);:LOCATE 40,y:PRINT CHR$(242);:b(1,y)=1:b(40,y)=1:NEXT
140 x=20:y=12:dx=1:dy=0:h=0:t=0:grow=4:score=0:pace=30
150 GOSUB 500:GOSUB 600
160 ' --- each move
170 due!=TIME+pace
180 WHILE TIME<due!
190 IF dy=0 THEN IF INKEY(0)=0 OR INKEY(72)=0 THEN nx=0:ny=-1 ELSE IF INKEY(2)=0 OR INKEY(73)=0 THEN nx=0:ny=1
200 IF dx=0 THEN IF INKEY(8)=0 OR INKEY(74)=0 THEN nx=-1:ny=0 ELSE IF INKEY(1)=0 OR INKEY(75)=0 THEN nx=1:ny=0
210 WEND
220 IF nx<>0 OR ny<>0 THEN dx=nx:dy=ny:nx=0:ny=0
230 x=x+dx:y=y+dy
240 IF b(x,y)=1 THEN 400
250 IF b(x,y)=2 THEN score=score+10:grow=grow+3:pace=MAX(12,pace-1):SOUND 1,60,20,12,1:GOSUB 500:GOSUB 600
260 b(x,y)=1:sx(h)=x:sy(h)=y:h=(h+1) MOD 1000
270 PEN 2:LOCATE x,y:PRINT CHR$(240);
280 IF grow>0 THEN grow=grow-1:GOTO 170
290 LOCATE sx(t),sy(t):PRINT " ";:b(sx(t),sy(t))=0:t=(t+1) MOD 1000
300 GOTO 170
400 ' --- ouch
410 SOUND 1,900,60,15,1,0,20
420 IF score>best THEN best=score
430 PEN 3:LOCATE 15,12:PRINT " GAME OVER ";:LOCATE 10,14:PRINT " Press SPACE to go again ";
440 GOSUB 600
450 WHILE INKEY(47)<>0 AND INKEY(76)<>0 AND INKEY(77)<>0:WEND
460 GOTO 100
500 ' --- an apple, somewhere that's empty
510 ax=INT(RND*38)+2:ay=INT(RND*21)+3:IF b(ax,ay)<>0 OR (ax=x AND ay=y) THEN 510
520 b(ax,ay)=2:PEN 3:LOCATE ax,ay:PRINT CHR$(241);:RETURN
600 PEN 1:LOCATE 2,1:PRINT "Score";score;:LOCATE 30,1:PRINT "Best";best;:RETURN
