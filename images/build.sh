#!/bin/sh
cd "$(dirname "$0")"
for i in pc web files; do
  docker build -t acme/$i:latest $i
done
