# AWS module

Enable the module through [profile dependencies](../../../docs/guides/mise-modules.md).

## Why this repository contains a public key

[aws-session-manager-public-key.asc](aws-session-manager-public-key.asc) is the
**public verification key** that AWS publishes for the Session Manager plugin
on Linux. It is safe to distribute. It cannot sign packages or grant access to
an AWS account.

The [Linux installer](install-session-manager.sh) verifies the downloaded
Debian package against its detached signature in an isolated GnuPG directory
before invoking apt. Keeping the reviewed key here lets the installer verify
downloads without fetching a new key alongside each package.

## Verify the key

Compare the fingerprint with the [AWS signing key and verification instructions](https://docs.aws.amazon.com/systems-manager/latest/userguide/install-plugin-linux-verify-signature.html).

```sh
gpg --show-keys --fingerprint src/modules/aws/aws-session-manager-public-key.asc
```

Expected fingerprint

```text
7959 6371 24CE 093A D501  D47A 2C4D 4AFF 6F67 57EE
```

If AWS rotates the key, confirm the replacement fingerprint in the AWS
documentation before updating the public key, this page and the checks in
[aws.bats](../../../dev/tests/cli/aws.bats). Stop if the fingerprints differ.
