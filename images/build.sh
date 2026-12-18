#!/bin/sh
cd "$(dirname "$0")"
for i in pc web files printer camera; do
  docker build -t acme/$i:latest $i
done
