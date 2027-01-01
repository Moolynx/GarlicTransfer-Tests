#!/bin/bash
# moves.sh PART TEST OUT.jpg WORDS SECONDS [NTH]: only the frames of the video that differ from the one before, from a mark on, side by side
D=/tmp/x$1; V=$D/$2.mp4; START=$(grep "^VIDEO $2 " $D/notes.txt | tail -1 | awk '{print $3}')
M=$(grep "$2\] MARK" $D/notes.txt | grep -- "$4" | sed -n "${6:-1}p" | sed 's/.*MARK \([0-9.]*\).*/\1/'); A=$(python3 -c "print($M-$START)")
ffmpeg -v info -y -ss $A -t $5 -i $V -vf "transpose=2,mpdecimate=hi=400:lo=200:frac=0.004,showinfo,scale=${W:-400}:-1,tile=4x${ROWS:-4}:padding=6" -frames:v 1 -q:v 4 $3 2>&1 | grep -o "pts_time:[0-9.]*" | cut -d: -f2 | tr '\n' ' ' | cut -c1-300; echo
