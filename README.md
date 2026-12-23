# DashComponentTools.jl

Turns React components for Dash into Julia packages, for use with the modernized
[Dash.jl fork](https://github.com/matheusdelimasilva/Dash.jl).

It wraps published Dash component libraries, such as Dash AG Grid and Dash Mantine Components.
Support for writing your own components in TypeScript is planned.

You need this package only to generate code. The generated packages depend on `DashBase` alone.

## Wrap a library

You need Julia 1.10 or later, Node.js 18 or later with npm, and git.

1. Create a folder with a `Project.toml` that has a `name`, a `uuid`, and `DashBase` in `[deps]`.
2. Add a `DashComponents.toml`. This one is for [AG Grid](examples/DashAgGrid.jl/DashComponents.toml):

   ```toml
   [package]
   namespace = "dash_ag_grid"    # the JavaScript variable the library defines
   prefix = "dag"                # AgGrid becomes dag_aggrid

   [source]
   bundle = "pypi:dash-ag-grid==31.3.1"

   [resources]
   main = "dash_ag_grid.min.js"
   cdn = "https://unpkg.com/dash-ag-grid@31.3.1/dash_ag_grid/"
   async = ["async-*.js"]        # loaded by the main file when needed
   dynamic = ["*.map"]           # served, never loaded by the page
   ```

3. Generate the package:

   ```julia
   using DashComponentTools
   generate("path/to/DashAgGrid.jl")
   ```

The first run downloads the library and the Node tools, and installs Chromium if needed.

| File | Edited by |
| --- | --- |
| `DashComponents.toml`, `Project.toml` | you |
| `src/<Package>.jl`, `src/helpers.jl` | you. Created if missing, then never changed |
| `src/generated.jl`, `deps/`, `DashComponents.lock` | `generate`. Commit them |

`generate` checks that the bundle exports every component and that the package loads. If anything
fails, the package stays as it was. `validate(dir)` does the same checks without writing.

## Config

| Key | Meaning |
| --- | --- |
| `[source] bundle` | `pypi:name==version`, or `path:folder` |
| `[source] repo`, `tag`, `components` | Where to read the components from when the wheel has no `metadata.json`. See the [Mantine config](examples/DashMantineComponents.jl/DashComponents.toml) |
| `[source] metadata` | A metadata file of your own |
| `[source] version` | Library version, when `bundle` does not say |
| `[resources] main`, `async`, `dynamic`, `ignore` | Every JavaScript and CSS file must be in one of these |
| `[components] exclude_paths`, `exclude` | Files and component names to leave out |
| `[components] rename` | Julia names by component name |
| `[types]` | Corrections, by type name, for types the extractor gets wrong |

## Using the components

```julia
dmc_button("Save"; id = "save", leftSection = html_i(className = "icon"))
dmc_button(id = "save") do
    "Save"
end
dmc_slider(vlaue = 3)   # dmc_slider has no property `vlaue`. Did you mean `value`?
```

- Props that take a JavaScript function are left out, because Julia cannot send one.
- Components work inside props such as `leftSection`, with the fork's support for
  `dash-metadata.json`.

## Tests

```julia
using Pkg
Pkg.test("DashComponentTools")
Pkg.test("DashComponentTools"; test_args = ["libraries"])   # AG Grid and Mantine, from the network
```

`node/extract-meta.js` comes from [Dash](https://github.com/plotly/dash) 4.5.2, under the license in
[node/LICENSE-dash](node/LICENSE-dash).
