id              : prisma-supply-chain-sbom-cyclonedx-sigstore
date            : 2026-12-30
updated         : 2026-12-30
title           : Supply-Chain Security for Dev Tools: CycloneDX SBOMs, Minimal Dependencies, and Sigstore in Prisma
subtitle        : Why dev tools belong in your threat model, why fewer dependencies reviewed on every release matter, and how we wired mix sbom.cyclonedx, Trivy, and Cosign into Prisma
author          : Manuel Rubio
category        : Security
group           : internals
tags            : erlang, elixir, prisma, sbom, cyclonedx, spdx, supply-chain, security, sigstore, trivy, hex
project         : prisma
repo            : https://github.com/altenwald/prisma
summary         : Why complaining that "nobody reads AI-generated code" while blindly pulling in hundreds or thousands of unread dependencies is deeply ironic—and how Prisma approaches supply-chain visibility with zero external runtime dependencies, continuous audits, and signed CycloneDX SBOMs.

There is a complaint you hear everywhere in software engineering these days: *"Nobody actually reads the code an AI generates."*

And yet, those very same teams will happily run a package manager command that pulls in dozens, hundreds—or in ecosystems like JavaScript, literally **thousands**—of transitive dependencies without ever reading a single line of them, without knowing who maintains them, and without knowing what they actually do when executed.

Ironic, isn't it?

We worry about reviewing a 50-line diff generated in front of us, while treating a sprawling tree of opaque third-party code as harmless background noise. And the irony goes even deeper when it comes to **dev tools**: because **Prisma** is a static analyzer and language server, most teams add it with `only: :dev, runtime: false` or run it as a standalone escript, so it never ships inside a production release tarball. Yet dev tools, linters, type checkers, and LSP servers run directly on developers' laptops and inside CI/CD runners—with full read/write access to source code, environment variables, and build pipelines. Giving users real visibility into what a tool actually pulls in is just as critical as auditing production code.

<!--more-->

---

## 1. Fewer Dependencies, Audited on Every Version

The simplest way to reduce supply-chain risk is also the most effective: **depend on as little external code as possible**.

Every package you add brings its own transitive dependency graph, its own maintainers, and its own license obligations. Just as importantly, **auditing a dependency once when you first add it is not enough**:
- A routine patch or minor bump can introduce a new transitive dependency.
- A previously clean package can receive a new CVE months later, or be retired on Hex.pm.
- A license can change between versions, or an upstream repository can be transferred.

That is why dependency hygiene has to be **continuous**: minimal by design, and re-verified on every commit, PR, and release.

In Prisma, that principle starts in `mix.exs`:
- **Zero external Hex dependencies at runtime**: Prisma relies only on Erlang/OTP (`compiler`, `syntax_tools`, `kernel`, `stdlib`) and Elixir.
- **`Apache-2.0` declared with an explicit SPDX identifier** so downstream consumers can parse licensing metadata without guesswork.
- **Dev-only tooling strictly isolated** (`only: :dev, runtime: false`), so documentation and SBOM generators never leak into runtime execution. Even adding `:sbom` itself pulls in transitive dev dependencies (`hex_core`, `optimus`, `protobuf`, `purl`), which is a great reminder of why isolating dev-only tools—and inspecting `mix.lock` on every update—matters.

---

## 2. SPDX vs. CycloneDX on the BEAM

If you have looked at **Erlang/OTP 28+** releases recently, you may have noticed two things:
1. **`SPDX-License-Identifier` headers** in source files (such as `Apache-2.0` or `ErlPL-1.1`).
2. An official **`bom.spdx.json`** SBOM attached to GitHub releases alongside a Sigstore signature (`bom.spdx.json.sigstore`) and OpenVEX references.

In the Elixir and Mix ecosystem, the **Erlang Ecosystem Foundation (EEF) Security Working Group** maintains the [`sbom`](https://hex.pm/packages/sbom) package (`mix sbom.cyclonedx`), which outputs **CycloneDX** while preserving **SPDX license identifiers** and **Package URLs (`pkg:hex/...` and `pkg:otp/...`)**.

For Prisma, CycloneDX 1.6 with SPDX license IDs gives us the best of both worlds:
- **Licensing clarity** via standard SPDX identifiers (`Apache-2.0`, `MIT`, `BSD-2-Clause`, etc.).
- **Security richness** out of the box—dependency graphs, `scope` separation (`required` vs. `excluded`), hashes, PURLs, and OSV.dev vulnerability matching.

---

## 3. What Prisma's First SBOM Revealed

Running `trivy fs` directly on a repository only tells part of the story—and can easily trip over non-production files. In Prisma, for example, `bench/corpus/` holds third-party benchmark corpora (such as RabbitMQ examples containing `pom.xml`, `Gemfile.lock`, and `packages.config`). Without a `trivy.yaml` excluding `_build`, `deps`, `bench`, `doc`, and `web/site`, a filesystem scan spends time trying to resolve example Maven POMs instead of inspecting Prisma.

Even when scoped to `mix.lock`, scanning the lockfile alone misses two crucial things: it treats `:dev` dependencies (`ex_doc`, `earmark_parser`, `makeup`) the same as runtime dependencies, and it cannot read Hex license metadata.

Running `mix sbom.cyclonedx -s 1.6 -t json -o bom.cdx.json` gave us a much clearer picture:
- **24 total components** in the full dev+runtime inventory:
  - **5 `required` runtime components**: `kernel`, `stdlib`, `compiler`, `syntax_tools`, and `elixir`. **0 external Hex packages.**
  - **19 `excluded` dev components**: `ex_doc`, `sbom`, and their transitive trees plus dev stdlib modules.
- **Full SPDX license resolution** across every component.
- **OSV.dev checks across `pkg:otp/...` as well as `pkg:hex/...`**: `mix sbom.cyclonedx` surfaced runtime advisories tied to the local OTP/Elixir toolchain itself (such as `xmerl`, `ssh`, `snmp`, and `public_key` advisories in OTP, or `URI.parse/1` / `JSON.decode/1` in Elixir), illustrating why **context matters**—most of those modules are unused or excluded in Prisma, and why generating release SBOMs with `--only prod` (and pairing SBOMs with VEX where applicable) avoids drowning users in irrelevant noise.

---

## 4. Continuous Verification in CI and Signed Releases

To make sure this is not a one-off check, we wired supply-chain verification directly into Prisma's GitHub Actions workflows:

1. **On every push to `main` and every pull request (`.github/workflows/ci.yml`):**
   - `mix hex.audit` checks `mix.lock` for retired or vulnerable Hex packages.
   - `mix sbom.cyclonedx -s 1.6 -t json -o bom.cdx.json` builds a fresh CycloneDX 1.6 SBOM.
   - `aquasecurity/trivy-action` scans `bom.cdx.json` and fails the build on `HIGH` or `CRITICAL` vulnerabilities, while uploading the SBOM as a CI artifact.

2. **On every published GitHub release (`.github/workflows/release.yml`):**
   - `mix sbom.cyclonedx -s 1.6 -t json --only prod -o bom.cdx.json` generates the clean runtime SBOM for the release.
   - **Sigstore / Cosign** signs `bom.cdx.json` keyless via GitHub OIDC (`bom.cdx.json.sigstore`), and both files are uploaded to the release alongside the release assets.

---

## Wrapping Up

Keeping dependencies minimal—zero external Hex packages at runtime—is the foundation. Pairing that minimalism with automated `mix hex.audit`, CycloneDX SBOM generation, Trivy checks on every PR, and Sigstore-signed release SBOMs ensures that every new version of Prisma remains just as transparent and verifiable as the first.
