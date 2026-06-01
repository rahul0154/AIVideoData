#!/bin/bash

set -e

# -------------------------------
# CONFIG
# -------------------------------
WIDTH=1920
HEIGHT=1080
FPS=30
CRF=18

# -------------------------------
# INPUT
# -------------------------------
if [ "$#" -ne 1 ]; then
  echo "❌ Usage: $0 <number_of_clips>"
  exit 1
fi

AUDIOCLEAN="audio.mp3"
AUDIO="audio_mix.mp3"
AUDIOBG="bg.mp3"
INTRO="title.mp4"
TITLE="intro.mp4"
COUNT="$1"

ffmpeg -i "$AUDIOCLEAN" -stream_loop -1 -i "$AUDIOBG" \
-filter_complex "[1:a]volume=0.30[bg];[0:a][bg]amix=inputs=2:duration=first:dropout_transition=2" \
-c:a libmp3lame -q:a 2 "$AUDIO"

# -------------------------------
# AUDIO LENGTH
# -------------------------------
AUDIO_LEN=$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$AUDIO")
TARGET_LEN=$(awk "BEGIN {print $AUDIO_LEN - 35}")

echo "🎧 Audio: $AUDIO_LEN"
echo "🎯 Target middle: $TARGET_LEN"

# -------------------------------
# STEP 1: NORMALIZE CLIPS
# -------------------------------
rm -f tmp_*.mp4
> loop_list.txt

CURRENT_LEN=0

for ((i=1; i<=COUNT; i++)); do
  FILE="${i}.mp4"
  OUT="tmp_$i.mp4"

  [ ! -f "$FILE" ] && echo "❌ Missing $FILE" && exit 1

  echo "🎬 Processing clip $i"

  ffmpeg -y -loglevel error -i "$FILE" \
    -vf "scale=${WIDTH}:${HEIGHT}:force_original_aspect_ratio=decrease,\
pad=${WIDTH}:${HEIGHT}:(ow-iw)/2:(oh-ih)/2" \
    -r $FPS \
    -c:v libx264 -crf $CRF -preset fast \
    -pix_fmt yuv420p \
    -an "$OUT"

  LEN=$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$OUT")

  # Decide how many times to repeat this clip
  # We divide remaining duration evenly across remaining clips
  REMAIN=$(awk "BEGIN {print $TARGET_LEN - $CURRENT_LEN}")
  REMAIN_CLIPS=$((COUNT - i + 1))

  TARGET_PER_CLIP=$(awk "BEGIN {print $REMAIN / $REMAIN_CLIPS}")

  REPEAT=$(awk "BEGIN {print int($TARGET_PER_CLIP / $LEN)}")

  # Ensure at least 1 repeat
  [ "$REPEAT" -lt 1 ] && REPEAT=1

  echo "   → Repeat $REPEAT times"

  for ((j=1; j<=REPEAT; j++)); do
    echo "file '$OUT'" >> loop_list.txt
    CURRENT_LEN=$(awk "BEGIN {print $CURRENT_LEN + $LEN}")
  done
done

# -------------------------------
# STEP 2: FINAL ADJUSTMENT (TAIL)
# -------------------------------
REMAIN=$(awk "BEGIN {print $TARGET_LEN - $CURRENT_LEN}")
echo "📉 Remaining after fill: $REMAIN"

if (( $(awk "BEGIN {print ($REMAIN > 0)}") )); then

  LAST="tmp_${COUNT}.mp4"
  LAST_LEN=$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$LAST")

  if (( $(awk "BEGIN {print ($REMAIN < $LAST_LEN)}") )); then
    echo "⏳ Trimming last clip"

    ffmpeg -y -loglevel error -i "$LAST" \
      -t $REMAIN \
      -c:v libx264 -crf $CRF -preset fast \
      -pix_fmt yuv420p \
      -an tail.mp4
  else
    echo "🐢 Slight slow on last clip"

    FACTOR=$(awk "BEGIN {print $REMAIN / $LAST_LEN}")

    ffmpeg -y -loglevel error -i "$LAST" \
      -vf "setpts=${FACTOR}*PTS" \
      -r $FPS \
      -c:v libx264 -crf $CRF -preset fast \
      -pix_fmt yuv420p \
      -an tail.mp4
  fi

  echo "file 'tail.mp4'" >> loop_list.txt
fi

# -------------------------------
# STEP 3: MERGE MIDDLE
# -------------------------------
ffmpeg -y -loglevel error -f concat -safe 0 -i loop_list.txt \
  -c:v libx264 -crf $CRF -preset fast \
  -pix_fmt yuv420p \
  middle.mp4

# -------------------------------
# STEP 4: INTRO + TITLE
# -------------------------------
for INPUT in "$INTRO" "$TITLE"; do
  NAME=$(basename "$INPUT")
  OUT="fixed_$NAME"

  ffmpeg -y -loglevel error -i "$INPUT" \
    -vf "scale=${WIDTH}:${HEIGHT}:force_original_aspect_ratio=decrease,\
pad=${WIDTH}:${HEIGHT}:(ow-iw)/2:(oh-ih)/2" \
    -r $FPS \
    -c:v libx264 -crf $CRF -preset fast \
    -pix_fmt yuv420p \
    -an "$OUT"
done

# -------------------------------
# STEP 5: FINAL STRUCTURE
# -------------------------------
cat > final_list.txt <<EOF
file 'fixed_$(basename "$INTRO")'
file 'fixed_$(basename "$TITLE")'
file 'middle.mp4'
file 'fixed_$(basename "$INTRO")'
EOF

ffmpeg -y -loglevel error -f concat -safe 0 -i final_list.txt \
  -c:v libx264 -crf $CRF -preset fast \
  -pix_fmt yuv420p \
  video_final.mp4

# -------------------------------
# STEP 6: ADD AUDIO
# -------------------------------
ffmpeg -y -loglevel error \
  -i video_final.mp4 \
  -i "$AUDIO" \
  -map 0:v -map 1:a \
  -c:v libx264 -crf $CRF -preset fast \
  -pix_fmt yuv420p \
  -c:a aac -b:a 192k \
  -movflags +faststart \
  -shortest final_output.mp4

sudo chmod 777 final_output.mp4
sudo chown rahul:rahul final_output.mp4

# -------------------------------
# CLEANUP TEMP FILES
# -------------------------------
echo "🧹 Cleaning up temp files..."

rm -f tmp_*.mp4
rm -f loop_list.txt
rm -f tail.mp4
rm -f middle.mp4
rm -f final_list.txt
rm -f fixed_*.mp4

echo "🗑️ Temp files removed"

echo "✅ DONE: final_output.mp4"