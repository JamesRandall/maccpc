10 ' Spirals: curves from two circles, with the inks going round
20 ' Written for MacCPC. Press ESC twice to stop it.
30 RANDOMIZE TIME:MODE 1:BORDER 0:INK 0,0
40 DEFINT a-z:DIM c(5),s!(225):FOR i=0 TO 5:READ c(i):NEXT
50 DATA 6,15,24,18,20,2
60 LOCATE 15,12:PRINT "One moment"
70 FOR i=0 TO 225:s!(i)=SIN(i*PI/90):NEXT
80 EVERY 10 GOSUB 300
90 ORIGIN 320,200
100 CLS:k=INT(RND*7)+3:b=INT(RND*50)+50
110 FOR j=0 TO 5
120 r=190-b-j*18:d=b-j*6:q=0
130 MOVE (r+d)*1.5,0
140 FOR i=2 TO 180 STEP 2
150 q=(q+k*2) MOD 180
160 DRAW (r*s!(i+45)+d*s!(q+45))*1.5,r*s!(i)+d*s!(q),1+j MOD 3
170 NEXT i,j
180 t!=TIME+1200:WHILE TIME<t!:WEND
190 GOTO 100
300 p=(p+1) MOD 6
310 FOR z=1 TO 3:INK z,c((p+z*2) MOD 6):NEXT
320 RETURN
