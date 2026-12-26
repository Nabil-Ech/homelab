#!/bin/sh
# ssh asks this script for the firewall password (lab default, override with FW_PASS)
echo "${FW_PASS:-opnsense}"
