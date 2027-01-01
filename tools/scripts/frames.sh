#!/bin/bash
# frames.sh PART TEST OUT.jpg WORDS [BEFORE] [SECONDS] [PER SECOND]: pictures of the video around a mark of the test, side by side
D=/tmp/x$1; V=$D/$2.mp4; START=$(grep "^VIDEO $2 " $D/notes.txt | tail -1 | awk '{print $3}')
M=$(grep "$2\] MARK" $D/notes.txt | grep -- "$4" | head -1 | sed 's/.*MARK \([0-9.]*\).*/\1/'); B=${5:-0}; S=${6:-3}; F=${7:-8}
A=$(python3 -c "print(max(0,$M-$START-$B))"); echo "mark at $(python3 -c "print($M-$START)") s of $(ffprobe -v error -show_entries format=duration -of csv=p=0 $V)"
N=$(python3 -c "print(-(-int($S*$F)//6))")
ffmpeg -v error -y -ss $A -t $S -i $V -vf "fps=$F,transpose=2,scale=${W:-520}:-1,tile=6x$N:padding=6" -frames:v 1 -q:v 4 $3
