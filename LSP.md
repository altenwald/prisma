# Language Server (`prisma_ls`)

Prisma includes a Language Server Protocol (LSP) server over stdio JSON-RPC for Erlang (`.erl`, `.hrl`) and Elixir (`.ex`, `.exs`).

`prisma_ls` parses and checks files in memory from their ASTs without loading modules into the BEAM code server (`code:load_*`), so module initialization and `-on_load` hooks are never executed.

## Starting the Server

```bash
# Standalone CLI
prisma lsp

# Rebar3 (Erlang)
rebar3 prisma lsp

# Mix (Elixir)
mix prisma.lsp
```

## Editor Configuration

### VS Code / Cursor

Install or link the extension from `editors/vscode/`, or point a generic LSP client at `prisma lsp`:

```json
{
  "prisma.serverPath": "prisma",
  "prisma.serverArguments": ["lsp"]
}
```

### Zed

Add to `settings.json`:

```json
{
  "lsp": {
    "prisma_ls": {
      "binary": {
        "path": "prisma",
        "arguments": ["lsp"]
      }
    }
  },
  "languages": {
    "Erlang": {
      "language_servers": ["prisma_ls", "!elp", "!erlang-ls"]
    },
    "Elixir": {
      "language_servers": ["prisma_ls", "..."]
    }
  }
}
```

### Emacs (`eglot`)

Add to `init.el`:

```elisp
(with-eval-after-load 'eglot
  (add-to-list 'eglot-server-programs
               '((erlang-mode elixir-mode elixir-ts-mode) . ("prisma" "lsp"))))
```

### Neovim (`nvim-lspconfig`)

```lua
local lspconfig = require('lspconfig')
local configs = require('lspconfig.configs')

if not configs.prisma_ls then
  configs.prisma_ls = {
    default_config = {
      cmd = {'prisma', 'lsp'},
      filetypes = {'erlang', 'elixir'},
      root_dir = function(fname)
        return lspconfig.util.root_pattern('rebar.config', 'mix.exs', '.git')(fname)
      end,
      settings = {},
    },
  }
end

lspconfig.prisma_ls.setup{}
```
