#!/bin/bash
# Run from your own computer (outside AWS).
# Usage: ./scripts/verify.sh <cloudfront-domain> <alb-dns-name>
set -u
CF="${1:?CloudFront domain, e.g. d111111abcdef8.cloudfront.net}"
ALB="${2:?Internal ALB DNS name, e.g. internal-lab-vpco-alb-123.us-east-1.elb.amazonaws.com}"

echo "== 1. CloudFront responds over HTTPS"
curl -s -o /dev/null -w "HTTP %{http_code}\n" "https://$CF/"
curl -sI "https://$CF/" | grep -iE "^(x-cache|via):"

echo "== 2. The internal ALB name resolves to private IPs"
nslookup "$ALB" | grep -A3 "Name:" || true

echo "== 3. The ALB is not reachable from the internet (expected: timeout)"
if curl -s -o /dev/null --max-time 5 "http://$ALB/"; then
  echo "UNEXPECTED: the ALB answered from the internet"
else
  echo "OK: no response from the ALB outside the VPC"
fi
