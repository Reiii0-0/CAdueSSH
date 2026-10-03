#!/bin/bash

CONFIG_FILE="../config.env"

echo "Running Configuration Validation Tests..."

if [ ! -f "$CONFIG_FILE" ]; then
    echo "FAIL: $CONFIG_FILE does not exist."
    exit 1
fi

echo "PASS: Config file exists."

source "$CONFIG_FILE"

# Validate required variables
REQUIRED_VARS=("TAILSCALE_IP" "SERVER_HOSTNAME" "SSH_PORT")
for var in "${REQUIRED_VARS[@]}"; do
    if [ -z "${!var}" ]; then
        echo "FAIL: Required variable $var is empty."
        exit 1
    fi
    echo "PASS: $var is set."
done

# Validate IP format
if [[ "$TAILSCALE_IP" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "PASS: TAILSCALE_IP format looks valid."
else
    echo "FAIL: TAILSCALE_IP format invalid."
    exit 1
fi

# Validate Port
if [[ "$SSH_PORT" =~ ^[0-9]+$ ]]; then
    echo "PASS: SSH_PORT is numeric."
else
    echo "FAIL: SSH_PORT is not numeric."
    exit 1
fi

echo "All config tests passed."
exit 0
