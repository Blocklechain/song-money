# Third-party notices

## Tencent Hunyuan 3D 2.0 (3D hero models)

Some 3D hero models in song.money (under `assets/models/hunyuan/`, when present)
are **Output of the Tencent Hunyuan 3D 2.0 model**, generated offline with
`Hunyuan3D-2mini` (shape) and the Hunyuan paint pipeline (texture) and used under
the **Tencent Hunyuan 3D 2.0 Community License Agreement** (release date
2025-01-21).

### Mandatory distribution constraints

The license imposes hard limits that this project is engineered to respect:

1. **Territory.** The license grant applies only within the "Territory", which
   **excludes the European Union, the United Kingdom, and South Korea**, and
   prohibits using, reproducing, modifying, distributing, or displaying the
   model's Output (the generated meshes) outside that Territory.
   - **Authoritative control:** the app is withdrawn from the App Store in the
     EU, UK, and South Korea via App Store Connect → *Pricing and Availability →
     Availability* (deselect all EU member states, United Kingdom, South Korea).
     This is a manual store step and must be kept in sync with every release.
   - **In-app defence-in-depth:** `scripts/legal/territory_gate.gd` resolves the
     device region and only loads the Hunyuan GLBs inside the Territory; outside
     it (or on an unknown region — fail closed) the game uses the fully-owned
     procedural meshes. No Hunyuan Output is shown to an EU/UK/SK user.

2. **Scale.** Above **1,000,000 monthly active users** a separate license must be
   requested from Tencent before continuing to exercise the license rights.

3. **Attribution.** This notice ships in the app (Settings → Legal / Credits) and
   in the repository. No Tencent trademark is used beyond this attribution.

4. **Acceptable Use Policy.** Generated content complies with the Hunyuan 3D 2.0
   Acceptable Use Policy.

The full license text is kept at `tools/hunyuan/LICENSE-HunYuan3D-2.0.txt`.

> The generated GLBs are **not required** to build or ship the game. With no GLBs
> present (or outside the Territory), song.money runs entirely on its own
> procedural 3D meshes, which carry no third-party license obligations.
