#!/usr/bin/env bash
# Drive a cloud run from the laptop over SSH. The server needs only SSH access.
#
#   cloud/remote.sh <ip> push      copy this repo, with its tracked results, to the server
#   cloud/remote.sh <ip> setup     one-time server setup (cloud/setup.sh)
#   cloud/remote.sh <ip> start     start ./reproduce.sh $LABEL (default aws) in tmux; survives SSH drops
#   cloud/remote.sh <ip> status    last lines of the run log
#   cloud/remote.sh <ip> fetch     copy results/$LABEL back into results/$LABEL
#   cloud/remote.sh <ip> ssh       open a shell on the server
#
# Knobs: SSH_USER=ubuntu, SSH_KEY=~/.ssh/<key>.pem (else your ssh-agent/config),
#        LABEL=aws (results/<LABEL>), VERSIONS, EXPS, REPEATS, MAXW (passed to reproduce.sh on start)
set -euo pipefail
cd "$(dirname "$0")/.."

IP=${1:?usage: cloud/remote.sh <ip> push|setup|start|status|fetch|ssh}
CMD=${2:?usage: cloud/remote.sh <ip> push|setup|start|status|fetch|ssh}
HOST=${SSH_USER:-ubuntu}@$IP
SSH_OPTS=(-o StrictHostKeyChecking=accept-new -o ServerAliveInterval=30)
[ -n "${SSH_KEY:-}" ] && SSH_OPTS+=(-i "$SSH_KEY")
DIR=freethreaded-vs-multiprocessing
LABEL=${LABEL:-aws}

case $CMD in
  push)
    rsync -az -e "ssh ${SSH_OPTS[*]}" --exclude '.venv/' --exclude 'results/*.tar.gz' ./ "$HOST:$DIR/"
    ssh "${SSH_OPTS[@]}" "$HOST" "mkdir -p $DIR/results" ;;
  setup)
    ssh "${SSH_OPTS[@]}" "$HOST" "bash $DIR/cloud/setup.sh" ;;
  start)
    # the run script goes over stdin, so no nested quoting; tmux keeps it alive
    ssh "${SSH_OPTS[@]}" "$HOST" "cat > $DIR/cloud/.start.sh && tmux new-session -d -s bench bash $DIR/cloud/.start.sh && echo started" <<RUN
export PATH=\$HOME/.local/bin:\$PATH VERSIONS="${VERSIONS:-3.14 3.15}"
${REPEATS:+export REPEATS=$REPEATS}
${MAXW:+export MAXW=$MAXW}
${EXPS:+export EXPS="$EXPS"}
cd \$HOME/$DIR && ./reproduce.sh $LABEL
echo "reproduce.sh exited with status \$?"
exec bash
RUN
    ;;
  status)
    ssh "${SSH_OPTS[@]}" "$HOST" "tail -n 15 $DIR/results/$LABEL/run.log 2>/dev/null; tmux capture-pane -p -t bench 2>/dev/null | grep -v '^$' | tail -n 3" ;;
  fetch)
    mkdir -p "results/$LABEL"
    rsync -az -e "ssh ${SSH_OPTS[*]}" "$HOST:$DIR/results/$LABEL/" "results/$LABEL/" && echo "-> results/$LABEL" ;;
  ssh)
    exec ssh "${SSH_OPTS[@]}" "$HOST" ;;
  *)
    echo "unknown command: $CMD"; exit 1 ;;
esac
