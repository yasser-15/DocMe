# DocMe for doctors

The web app a doctor and their clinic use: visits, profile, services and calendars.
Chrome and Edge can install it as a desktop app (the icon at the right of the address
bar).

```powershell
.\build.ps1 server run     # the server, in one window
.\build.ps1 web            # http://localhost:8080, in another
.\build.ps1 web build      # packages/provider_app/build/web, to put on a web server
```
