# CLAUDE.md

Instruções para o Claude Code neste repositório.

## Arquivos de ambiente (segredos)

- **Não ler** arquivos `.env` nem `.env.*` (ex.: `.env.local`, `.env.production`, `.env.development.local`).
- **Não editar** nem criar arquivos `.env` ou `.env.*` com valores reais.
- **Exceção:** `.env.example` pode ser lido livremente e serve de referência para os nomes das variáveis.
- Isso vale também para comandos de shell (`cat`, `grep`, `sed`, `source` etc.) que exponham o conteúdo desses arquivos.
- Se precisar de um valor de ambiente, pergunte ao usuário ou use `.env.example`.

As regras acima também são aplicadas em `.claude/settings.json` (`permissions.deny`).
