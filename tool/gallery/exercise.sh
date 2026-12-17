#!/bin/bash
set -euo pipefail
: "$GALLERY_TEST_CP"
scratch=$(mktemp -d)
trap 'rm -f "$scratch/clip.mp4"; rmdir "$scratch"' EXIT
ffmpeg -v error -f lavfi -i testsrc2=size=1280x720:rate=30 -t 3 -c:v libx264 -preset ultrafast -crf 12 -g 30 -pix_fmt yuv420p "$scratch/clip.mp4"
# Keep almost all of the file video data. Finish with one valid ISO BMFF free box.
ffmpeg -v error -stream_loop -1 -i "$scratch/clip.mp4" -c copy -movflags empty_moov+frag_keyframe+default_base_moof -fs 1980000000 -f mp4 pipe:1 |
python3 -c '
import sys,struct
n=0
while b:=sys.stdin.buffer.read(262144):
    sys.stdout.buffer.write(b)
    n+=len(b)
print("Video stream bytes:",n,file=sys.stderr)
assert 1970000000<=n<=1999999992
rest=2000000000-n
sys.stdout.buffer.write(struct.pack(">I4s",rest,b"free"))
sys.stdout.buffer.write(bytes(rest-8))
' | java -Xmx128m -cp "$GALLERY_TEST_CP" io.github.nahida4479.ripplo.mesh.GalleryTransferKt |
ffprobe -v error -count_packets -select_streams v:0 -show_entries stream=codec_name,width,height,nb_read_packets -of compact pipe:0
