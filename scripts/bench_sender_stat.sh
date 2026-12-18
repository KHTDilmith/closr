#!/system/bin/sh
CHUNK=$1
PEER=$2
PORT=$3
FP=$4
FILE=$5

export BESIDE_CHUNK_SIZE=$CHUNK
/data/local/tmp/benchmark_sender "${PEER}:${PORT}" "$FP" "$FILE" /data/local/tmp/bench_config "Redmi Note 11" > /data/local/tmp/sender_run.log 2>&1 &
PID=$!
LAST_STAT=""
while kill -0 $PID 2>/dev/null; do
    STAT=$(cat /proc/$PID/stat 2>/dev/null)
    if [ -n "$STAT" ]; then
        LAST_STAT="$STAT"
    fi
    sleep 0.05
done
wait $PID
EXIT_CODE=$?
echo "EXIT_CODE: $EXIT_CODE"
echo "FINAL_STAT: $LAST_STAT"
cat /data/local/tmp/sender_run.log
