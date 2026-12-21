COMMUNITY GAME HUB — PHASE 11 AUTOMATED BUILD SETUP

WHAT THIS PACKAGE CONTAINS
- app/CommunityGameHub/: source application files extracted from the supplied 1.3.4 ZIP.
- .github/workflows/build-test-release.yml: GitHub Actions workflow that synchronizes the launcher version, validates PowerShell syntax, builds the .NET rollback runtime, runs the included self-test, packages the application, calculates SHA-256, creates a GitHub Release, and publishes manifest.json.

INSTALLATION INTO YOUR REPOSITORY
1. Download and extract this setup ZIP on your PC.
2. Open https://github.com/BigHazi/rift-link-updates
3. Use Add file > Upload files to upload the CONTENTS of this extracted folder into the repository root:
   - upload the app folder
   - upload the .github folder (merge it with the existing .github folder; do not delete your old workflow)
4. Commit the upload to main.
5. In Settings > Actions > General, set Workflow permissions to Read and write permissions, then save.
6. Open Actions and select "Build, test, release and publish Community Game Hub".
7. Run with a NEW version number, e.g. 1.3.5. Do not reuse 1.3.4 because that release tag already exists.
8. The workflow builds from app/CommunityGameHub. You no longer need to manually create a release ZIP or calculate a hash.

IMPORTANT
- This setup uses the supplied 1.3.4 source package as its starting baseline. It does not invent new application features.
- The included self-test is run in CI, but the Windows GUI still needs manual testing on your PC.
- Keep the existing release-and-publish workflow and historical releases until this new workflow has completed successfully.
- The app folder must be kept in the repository and updated with future source changes. Future releases then need only a version, minimum version, and release notes.
- The workflow refuses to overwrite an existing GitHub release tag.
