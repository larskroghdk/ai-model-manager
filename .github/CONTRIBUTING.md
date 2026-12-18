# Contributing to AI Model Manager

Use a bug report or feature request for public discussion. Follow the [security policy](SECURITY.md) for sensitive reports and the [code of conduct](CODE_OF_CONDUCT.md) in all discussions.

1. Create a branch from `main`. Keep each change focused on one problem.
2. Maintain compatibility with PowerShell 7.6 on Windows. Keep configuration writes opt-in and preserve unrelated agent settings.
3. Run the [offline checks](../README.md#development) from the repository root.
4. Test affected behavior in a disposable Windows account. Use sample settings and provide `AA_API_KEY` through the environment only.
5. Open a pull request against `main`. Link the issue, describe user-visible changes, and include sanitized test results.

For changes to configuration handling, compare agent files before and after a report-only run. Test `-Apply` with a controlled policy, then use `-Restore` with the backup ID and compare the restored files with the originals. For scheduling changes, verify the task action and arguments and remove the test task afterward.
