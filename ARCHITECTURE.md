# Arquitetura de Agentes — public-data-portugal

Documento de design para automação da manutenção e crescimento do catálogo de dados públicos portugueses.

---

## 1. Visão Geral

Este repositório é um catálogo estático em Markdown com **58+ entradas** de APIs, RSS feeds e fontes Open Data de entidades portuguesas, organizado em 9 categorias. A manutenção é totalmente manual via Pull Requests.

**Objetivo:** Introduzir agentes automatizados que garantam a qualidade, atualidade e crescimento do catálogo sem sobrecarregar os maintainers.

### Problemas atuais

| Problema | Impacto |
|----------|---------|
| Links partidos (⁉️ e URLs inativas) | Utilizadores encontram recursos indisponíveis |
| Sem validação automática de PRs | Entradas inconsistentes entram no catálogo |
| Descoberta de novas fontes é manual | O catálogo fica desatualizado |
| Sem verificação periódica de APIs | Não se sabe quais endpoints deixaram de funcionar |

---

## 2. Arquitetura de Agentes

```
┌─────────────────────────────────────────────────────────┐
│                    GitHub Actions (CI/CD)                │
│                    Orquestrador central                  │
├────────┬────────────┬──────────────┬────────────────────┤
│        │            │              │                    │
│   ┌────▼────┐  ┌────▼─────┐  ┌────▼─────┐  ┌─────────▼──┐
│   │  Link   │  │ Schema   │  │ Discovery│  │   PR       │
│   │ Checker │  │ Validator│  │  Agent   │  │  Reviewer  │
│   │  Agent  │  │  Agent   │  │          │  │   Agent    │
│   └────┬────┘  └────┬─────┘  └────┬─────┘  └─────┬──────┘
│        │            │              │               │
│        ▼            ▼              ▼               ▼
│   Issue/PR     Check status    Draft PR      Review comment
└─────────────────────────────────────────────────────────┘
```

### 2.1 Link Checker Agent

**Responsabilidade:** Verificar periodicamente se os URLs listados no README estão acessíveis.

**Trigger:** Cron semanal (GitHub Actions schedule)

**Lógica:**
1. Fazer parse do `README.md` e extrair todos os URLs das tabelas
2. Para cada URL, fazer HTTP HEAD request (fallback para GET)
3. Classificar resultado: `✅ OK` | `⚠️ Redirect` | `❌ Broken` | `⏱️ Timeout`
4. Se encontrar links partidos:
   - Criar/atualizar uma **Issue** com relatório detalhado
   - Marcar entradas com `⁉️` que confirmem estar inacessíveis

**Configuração:**
```yaml
# .github/workflows/link-checker.yml
name: Link Checker
on:
  schedule:
    - cron: '0 6 * * 1'  # Segundas às 06:00 UTC
  workflow_dispatch: {}

jobs:
  check-links:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: actions/setup-python@v5
        with:
          python-version: '3.12'
      - run: pip install -r scripts/requirements.txt
      - run: python scripts/link_checker.py
      - name: Create issue if broken links found
        if: failure()
        uses: actions/github-script@v7
        with:
          script: |
            // Lê relatório e cria/atualiza issue
```

**Output:** `reports/link-check-report.json`
```json
{
  "timestamp": "2026-04-09T06:00:00Z",
  "total": 58,
  "ok": 45,
  "broken": 8,
  "redirect": 3,
  "timeout": 2,
  "results": [
    {
      "name": "Lisboa Aberta",
      "url": "http://lisboaaberta.cm-lisboa.pt/...",
      "status": 404,
      "category": "Governo",
      "classification": "broken"
    }
  ]
}
```

---

### 2.2 Schema Validator Agent

**Responsabilidade:** Validar que cada entrada no README segue a estrutura obrigatória definida nas regras de contribuição.

**Trigger:** Pull Request (CI check)

**Regras de validação:**
1. Cada entrada deve ter exatamente 5 colunas: `Nome`, `Info`, `Tipo`, `Spec`, `Docs`
2. `Nome` deve ser um link Markdown válido `[texto](url)`
3. `Tipo` deve ser um de: `API`, `RSS`, `Open Data`
4. `Spec` e `Docs` devem ser `✅(url)`, `❌`, ou `⁉️`
5. A entrada deve estar na secção de categoria correta
6. Não devem existir entradas duplicadas (mesmo URL)

**Implementação:**
```python
# scripts/schema_validator.py
import re
import sys

VALID_TYPES = {"API", "RSS", "Open Data"}
VALID_STATUS = {"✅", "❌", "⁉️"}
ENTRY_PATTERN = re.compile(
    r'\|\s*\[(.+?)\]\((.+?)\)\s*\|'  # Nome + URL
    r'\s*(.+?)\s*\|'                   # Info
    r'\s*(.+?)\s*\|'                   # Tipo
    r'\s*(.+?)\s*\|'                   # Spec
    r'\s*(.+?)\s*\|?'                  # Docs
)

def validate_readme(path="README.md"):
    errors = []
    with open(path) as f:
        lines = f.readlines()

    for i, line in enumerate(lines, 1):
        match = ENTRY_PATTERN.match(line.strip())
        if not match:
            continue

        name, url, info, tipo, spec, docs = match.groups()
        tipo = tipo.strip()

        if tipo not in VALID_TYPES:
            errors.append(f"L{i}: Tipo inválido '{tipo}' (esperado: {VALID_TYPES})")

        if not url.startswith(("http://", "https://")):
            errors.append(f"L{i}: URL inválido para '{name}'")

    return errors
```

**GitHub Actions:**
```yaml
# .github/workflows/validate-pr.yml
name: Validate PR
on:
  pull_request:
    paths: ['README.md']

jobs:
  validate:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: actions/setup-python@v5
        with:
          python-version: '3.12'
      - run: python scripts/schema_validator.py
```

---

### 2.3 Discovery Agent

**Responsabilidade:** Descobrir novas fontes de dados públicos portugueses que ainda não estão no catálogo.

**Trigger:** Cron mensal + manual

**Estratégias de descoberta:**
1. **dados.gov.pt API** — Consultar o portal oficial de dados abertos
2. **GitHub Search** — Procurar repositórios com tags `portugal`, `open-data`, `api-portugal`
3. **Portais municipais** — Verificar novos portais de dados abertos de câmaras
4. **European Data Portal** — Filtrar datasets de Portugal

**Fluxo:**
```
Fontes conhecidas → Scraping/API calls → Deduplicação → Formatação → Draft PR
```

**Implementação:**
```python
# scripts/discovery_agent.py
import requests

KNOWN_URLS = set()  # Preenchido via parse do README

def discover_dados_gov():
    """Consulta a API do dados.gov.pt para novos datasets."""
    resp = requests.get(
        "https://dados.gov.pt/api/1/datasets/",
        params={"page_size": 50, "sort": "-created"}
    )
    datasets = resp.json().get("data", [])
    new_entries = []
    for ds in datasets:
        url = ds.get("page", "")
        if url and url not in KNOWN_URLS:
            new_entries.append({
                "name": ds["title"],
                "info": ds.get("description", "")[:80],
                "url": url,
                "type": "Open Data",
                "category": "Governo"
            })
    return new_entries

def discover_github():
    """Procura repositórios portugueses de dados abertos no GitHub."""
    resp = requests.get(
        "https://api.github.com/search/repositories",
        params={"q": "portugal open-data language:python", "sort": "updated"}
    )
    # Filtrar e formatar resultados
    ...
```

**Output:** Pull Request automático com novas entradas propostas, marcadas para revisão humana.

---

### 2.4 PR Reviewer Agent

**Responsabilidade:** Fazer review automático de PRs que adicionam ou modificam entradas.

**Trigger:** Pull Request events

**Checks realizados:**
1. Executar Schema Validator (secção 2.2)
2. Verificar que os URLs adicionados estão acessíveis (HEAD request)
3. Verificar se a entrada já existe (deduplicação)
4. Verificar que a categoria está correta
5. Deixar comentário de review com resultado

**Implementação via GitHub Actions:**
```yaml
# .github/workflows/pr-review.yml
name: PR Review
on:
  pull_request:
    types: [opened, synchronize]
    paths: ['README.md']

jobs:
  review:
    runs-on: ubuntu-latest
    permissions:
      pull-requests: write
    steps:
      - uses: actions/checkout@v4
      - uses: actions/setup-python@v5
        with:
          python-version: '3.12'
      - run: pip install -r scripts/requirements.txt
      - name: Run review checks
        run: python scripts/pr_reviewer.py
        env:
          GITHUB_TOKEN: ${{ secrets.GITHUB_TOKEN }}
          PR_NUMBER: ${{ github.event.pull_request.number }}
```

---

## 3. Estrutura de Ficheiros

```
public-data-portugal/
├── README.md                          # Catálogo (existente)
├── ARCHITECTURE.md                    # Este documento
├── scripts/
│   ├── requirements.txt               # Dependências Python
│   ├── link_checker.py                # Agente de verificação de links
│   ├── schema_validator.py            # Agente de validação de schema
│   ├── discovery_agent.py             # Agente de descoberta
│   ├── pr_reviewer.py                 # Agente de review de PRs
│   └── readme_parser.py               # Utilitário partilhado — parse do README
├── .github/
│   └── workflows/
│       ├── link-checker.yml           # Cron semanal
│       ├── validate-pr.yml            # CI em PRs
│       ├── pr-review.yml              # Review automático
│       └── discovery.yml              # Cron mensal
└── reports/                           # Gerado automaticamente
    └── .gitkeep
```

---

## 4. Dependências

```txt
# scripts/requirements.txt
requests>=2.31.0
```

Sem frameworks pesados — apenas `requests` para HTTP e a biblioteca standard do Python para parsing e validação.

---

## 5. Prioridades de Implementação

| Fase | Agente | Esforço | Valor |
|------|--------|---------|-------|
| **1** | Schema Validator | Baixo | Alto — previne entradas mal formatadas |
| **2** | Link Checker | Baixo | Alto — identifica 23 entradas com ⁉️ |
| **3** | PR Reviewer | Médio | Médio — combina validação + link check |
| **4** | Discovery Agent | Alto | Médio — requer curadoria humana |

---

## 6. Considerações

### Segurança
- Nenhum segredo é necessário para os agentes básicos (link checker, validator)
- O PR Reviewer necessita de `GITHUB_TOKEN` (disponível automaticamente no Actions)
- O Discovery Agent pode necessitar de tokens de API para fontes externas

### Rate Limiting
- Link Checker: delay de 1s entre requests para evitar bloqueios
- GitHub API: respeitar limite de 60 req/hora (sem auth) ou 5000/hora (com token)
- dados.gov.pt: sem limites documentados, usar delay conservador

### Falsos Positivos
- Alguns sites bloqueiam HEAD requests → fallback para GET
- Sites com Cloudflare/WAF podem retornar 403 → marcar como "needs manual check"
- Rate limiting temporário não significa link partido → retry com backoff

---

## 7. Métricas de Sucesso

- **Cobertura de validação:** 100% das entradas verificadas semanalmente
- **Tempo de resposta a links partidos:** < 7 dias entre deteção e issue criada
- **PRs com formato correto:** > 95% passam validação automática
- **Novas fontes descobertas:** ≥ 5 por trimestre
