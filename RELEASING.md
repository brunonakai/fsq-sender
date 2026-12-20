# Releasing a new version

Run these in PowerShell, from the project folder. Replace `X.Y.Z` with the new version.

1. Edit the version in `hook/FlightSquadHook.lua` (`version = "fsq-hook X.Y.Z"`).
2. Check the file's SHA256:

   ```powershell
   (Get-FileHash hook\FlightSquadHook.lua -Algorithm SHA256).Hash
   ```

3. Commit (message in English) and push:

   ```powershell
   git add -A
   git commit -m "Hook X.Y.Z: short description"
   git push origin main
   ```

4. Create the release and mark it as Latest (the setup menu finds new versions through `releases/latest`):

   ```powershell
   gh release create vX.Y.Z --title "FSQ Sender X.Y.Z" --latest --notes "What changed"
   ```

   Without `gh`: GitHub web > Releases > Draft a new release, with **Set as the latest release** checked.

5. Check that the release webhook delivery returned `200` (repository Settings > Webhooks > Recent Deliveries) and that
   flightsquad.net > Administration > DCS hook version shows the new version. If not, use the **Verificar agora** button.
6. Update each server and restart DCS:

   ```powershell
   irm https://flightsquad.net/fsq | iex
   ```

Never put a server token (or any other secret) in the repository.
