# SFTP Artifact Upload

A [Bitrise](https://bitrise.io) step that uploads build artifacts to a remote server via SFTP.

## Features

- **SSH key authentication** (recommended) or **password authentication**
- Upload **multiple files** per run — newline-separated paths, glob patterns supported (`*.ipa`, `build/**/*.apk`)
- **Recursive directory upload**
- Creates the remote target directory (including parents) if it does not exist
- Optional host key verification

## Usage

Add the step to your workflow:

```yaml
- sftp-artifact-upload:
    inputs:
      - hostname: sftp.example.com
      - username: $SFTP_USERNAME
      - ssh_private_key: $SFTP_SSH_KEY
      - artifact_path: $BITRISE_IPA_PATH
      - remote_path: /uploads/builds
```

Store credentials (`$SFTP_USERNAME`, `$SFTP_SSH_KEY` or `$SFTP_PASSWORD`) as [Secrets](https://devcenter.bitrise.io/en/builds/secrets.html) in your app's settings — never commit them to `bitrise.yml`.

### Inputs

| Input | Description | Required | Default |
|---|---|---|---|
| `hostname` | Hostname or IP of the SFTP server | ✓ | – |
| `port` | Server port | ✓ | `22` |
| `username` | Username | ✓ | – |
| `ssh_private_key` | SSH private key (content or file path). Recommended auth method. | one of key/password | – |
| `password` | Password (used only if no key is given). Requires `sshpass`, installed automatically. | one of key/password | – |
| `artifact_path` | File(s)/directory(ies) to upload. Newline-separated, globs supported. | ✓ | `$BITRISE_DEPLOY_DIR` |
| `remote_path` | Remote directory to upload into (created if missing) | ✓ | – |
| `verify_host_key` | Verify server host key against `known_hosts` (`yes`/`no`) | – | `no` |
| `debug_mode` | Verbose logging (`yes`/`no`) | – | `no` |

### Outputs

| Output | Description |
|---|---|
| `SFTP_UPLOAD_REMOTE_PATH` | The remote directory the artifacts were uploaded into |

## Testing locally

1. Install the [Bitrise CLI](https://devcenter.bitrise.io/en/bitrise-cli.html).
2. Create a `.bitrise.secrets.yml` (gitignored) next to `bitrise.yml`:

   ```yaml
   envs:
     - SFTP_HOSTNAME: sftp.example.com
     - SFTP_PORT: "22"
     - SFTP_USERNAME: myuser
     - SFTP_SSH_KEY: |-
         -----BEGIN OPENSSH PRIVATE KEY-----
         ...
         -----END OPENSSH PRIVATE KEY-----
     - SFTP_REMOTE_PATH: /uploads/test
   ```

3. Run the test workflow:

   ```bash
   bitrise run test
   ```

## License

[MIT](LICENSE)
