---
layout: default
title: Apoiar o CloudCartridge
description: Canais oficiais e voluntarios para apoiar o desenvolvimento open-source do CloudCartridge
---

# Apoiar o CloudCartridge

O **CloudCartridge** é um projeto gratuito e de código aberto sob a [licença MIT](../LICENSE). Todos os recursos do software funcionam sem paywall, sem assinatura obrigatória e sem anúncios.

> **Aviso de transparência:** qualquer contribuição é **100% voluntária** e destina-se exclusivamente à manutenção, testes e evolução do software open-source. Doações **não** concedem acesso a ROMs, ISOs, BIOS, firmwares ou acervos de jogos.

---

## Canais no Brasil

| Método | Status | Link / Chave |
|---|---|---|
| **Pix (Chave Aleatória / QR Code)** | *Em preparação* | *(preencher em `support.json` e gerar QR via `Gerar_QR_Doacao.ps1`)* |
| **LivePix** | *Em preparação* | *(preencher em `support.json`)* |
| **APOIA.se (mensal)** | *Em preparação* | *(preencher em `support.json`)* |

<!-- Quando gerar o QR Code com .\Gerar_QR_Doacao.ps1 -Payload "<seu-pix-ou-link>" -Apply, descomente abaixo:
### QR Code Pix
![QR Code de apoio ao CloudCartridge](assets/doacao-qr.png)
-->

---

## Canais Internacionais (Global)

| Plataforma | Status | Link |
|---|---|---|
| **GitHub Sponsors** | **Ativo** | [github.com/sponsors/forjaRPGtv](https://github.com/sponsors/forjaRPGtv) |
| **Ko-fi** *(0% taxa da plataforma)* | **Ativo** | [ko-fi.com/arthurreiferri](https://ko-fi.com/arthurreiferri) |
| **Buy Me a Coffee** | *Em preparação* | *(preencher em `support.json` e `.github/FUNDING.yml`)* |
| **Patreon** *(mensal)* | *Em preparação* | *(preencher em `support.json` e `.github/FUNDING.yml`)* |
| **PayPal.me** | *Em preparação* | *(preencher em `support.json`)* |

---

## Como o mantenedor ativa os canais

1. Preencha os links ou chave Pix aleatória em `support.json` na raiz do repositório (deixe vazios os canais que não usar).
2. Descomente os respectivos canais em `.github/FUNDING.yml` para ativar o botão **Sponsor** no topo do GitHub.
3. Para gerar o QR Code localmente (sem enviar dados pela rede):
   ```powershell
   .\Gerar_QR_Doacao.ps1 -Payload "SEU_CODIGO_PIX_OU_LINK" -Apply
   ```
4. Atualize esta página (`docs/APOIE.md`) com os links ativos. A tela **Apoiar o Projeto** na bandeja do sistema passa a exibir automaticamente tudo o que estiver preenchido em `support.json`.
