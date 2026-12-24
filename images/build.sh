#!/bin/sh
cd "$(dirname "$0")"
for i in pc web files files-ad dc printer camera proxy remote; do
  docker build -t acme/$i:latest $i
done
