#!/usr/bin/env bash
# 04-verify.sh - quick end-to-end checks from your laptop (public side only)
source "$(dirname "$0")/lib.sh"
: "${LB_PUBLIC_IP:?Run 03-launch-instances.sh first}"

echo "1) LB health:";        curl -s  "http://$LB_PUBLIC_IP/lb-health"
echo "2) Frontend page:";    curl -sI "http://$LB_PUBLIC_IP/" | head -n 1
echo "3) API via LB:";       curl -s  "http://$LB_PUBLIC_IP/api/tasks" | head -c 300; echo
echo "4) Isolation (should time out / fail):"
curl -s -m 5 "http://$FE_A_IP/" >/dev/null && echo "   FAIL: frontend reachable from internet" || echo "   OK: private frontend not reachable"
