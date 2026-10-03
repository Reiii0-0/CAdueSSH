# SSH Certificate Authority (CA)

This directory contains scripts and configurations for managing the CAdueSSH Certificate Authority.

## Purpose
The SSH CA eliminates Trust On First Use (TOFU). By having clients trust a single CA public key, and signing server host keys with the CA private key, clients can cryptographically verify the server's identity on the very first connection attempt, neutralizing MITM attacks.

## Usage
The CA is automatically generated and configured during the `setup.sh server` process. Manual intervention is rarely required unless keys are compromised or rotation is necessary.

## Security Warning
**CRITICAL:** The CA private key must be kept strictly confidential. If an attacker gains access to the CA private key, they can forge server identities and conduct seamless MITM attacks.
