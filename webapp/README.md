# Lantern renderer

This TypeScript and Vite application provides Lantern’s catalog, search, title, and library screens. Windows and macOS load it inside Electron. The Android branch bundles it in Android WebView and connects it to Android’s Media3 player.

`src/lib/addon.ts` handles the Stremio add-on protocol. Lantern uses Cinemeta for the default catalog and metadata. `src/lib/streamRanking.ts` ranks playable sources and `src/lib/search-relevance.ts` compares catalog titles with the query.

From the repository root, run the following commands to work on the renderer:

```sh
npx --yes npm@12.2.0 --prefix webapp ci
npx --yes npm@12.2.0 --prefix webapp run dev
npx --yes npm@12.2.0 --prefix webapp run typecheck
npm run test:renderer
```

The browser dev server is useful for UI work. Use the [platform build instructions](../docs/building.md) to test native playback and remote controls.

This renderer is derived from the [VortX web client](https://github.com/VortXTV/VortX/tree/47a19146ace1e821231d577d7b7e95af6e1f1921/webapp). See the [license](../LICENSE) and [third-party notices](../THIRD-PARTY-NOTICES.md).
