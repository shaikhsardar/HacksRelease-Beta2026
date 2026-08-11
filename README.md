# HacksRelease Static Site

A polished, dependency-free static edition of HacksRelease. It includes 980 migrated WordPress articles, responsive layouts, theme persistence, article filtering and search, newsletter validation, accessibility support, and reduced-motion preferences.

## Run locally

Open `index.html` directly, or serve the folder with any static server:

```powershell
python -m http.server 8080
```

Then visit `http://localhost:8080`.

## Deploy to GitHub Pages

1. Push this folder to a GitHub repository.
2. Open **Settings → Pages**.
3. Under **Build and deployment**, choose **Deploy from a branch**.
4. Select the `main` branch and `/ (root)`, then save.

No build configuration is required.

The included `CNAME` file configures the site for `hacksrelease.com`. Only change the domain's DNS after the new deployment has been verified at its temporary GitHub Pages URL.

## Deploy to Azure Static Web Apps

Create a Static Web App from the Azure portal and connect the repository. Use these build settings:

- App location: `/`
- API location: leave empty
- Output location: leave empty

The generated GitHub Actions workflow will publish the site. Azure Static Web Apps has a free tier suitable for this project.

For Azure, add `hacksrelease.com` as a custom domain after deployment verification, complete Azure's DNS validation, and then update the production DNS record. The included `staticwebapp.config.json` adds a custom 404 response and baseline security headers.

## Customize

- Re-run `tools/import-wordpress.ps1` to refresh published articles from WordPress.
- Run `tools/localize-article-images.ps1` after an import to download responsive article images and remove fragile hotlinks. Add `-UseFallbackForUnavailable` when legacy sources reject downloads; those images are replaced with the local HacksRelease article graphic instead of remaining broken.
- Article metadata is generated in `data/posts.json`.
- Adjust colors and layout variables at the top of `styles.css`.
- Replace `assets/cyber-hero.png` with another wide image while keeping the same filename.

The newsletter form is an interactive front-end demo. Connect it to a service such as Buttondown, Mailchimp, or an Azure Function before collecting real subscriptions.
