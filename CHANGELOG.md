# Changelog

As mudanças relevantes do CloudCartridge são registradas neste arquivo. O projeto ainda não adotou versionamento semântico público; os marcos usam data e evidência de validação.

## Não publicado

### Adicionado

- Modo popout wireframe compacto (`-Popout`) com tamanho fixo (`66x9`), ancoragem configurável (`popout_corner`), opção `popout_close_on_complete` e Always-on-Top via `conhost.exe` durante o download.
- Ícone transparente da fita de SNES cinza claro na bandeja do sistema (`CloudCartridge.Tray.ps1` + `assets/cloudcartridge-tray.ico`) com menu no botão esquerdo/direito para cache/retenção, Save Doctor, detecção automática e apontamento manual de emuladores (com backup), prévia de playlists/capas e preferências do popout.
- Monitor silencioso no logon do Windows (`Setup_Background_Watcher.ps1` e `Instalar_Monitor_Segundo_Plano.cmd`) com tarefa agendada por usuário para Watcher e Bandeja e trava de instância única (`Mutex`).
- Unificação do `Sync-CloudSaves` em `CloudROM_Telemetry.ps1` e `CloudROM_Launcher.ps1` com o motor três-vias `Invoke-CloudCartridgeSaveReconcileGuarded` do Save Guardian (versionamento, locks e preservação de conflitos).
- Utilitário local `Gerar_QR_Doacao.ps1` com modo prévia para geração offline de QR Code de doação.
- Resolução dinâmica de diretórios de saves/states a partir do `retroarch.cfg` (`Get-CloudCartridgeLocalSaveDirectories`).

### Corrigido

- Barra de download da telemetria migrada de coordenadas fixas para âncoras dinâmicas, eliminando sobrescrita de linhas, quebra de texto e rolagem indevida.
- Watcher migrado de `Register-ObjectEvent` para monitoramento robusto por assinatura de arquivo com suporte a caminhos `.zip#rom` e `content_history_path` do `retroarch.cfg`.
- Removido `-LaunchAfter:$false` incompatível com `powershell.exe -File` no PowerShell 5.1 e corrigido `$PSScriptRoot` nos parâmetros padrão do Watcher.
- `Abrir_RetroArch_com_Telemetria.cmd` agora preserva o monitor silencioso em segundo plano ao fechar o RetroArch.
- Diagnóstico em máquinas sem a unidade `Z:` agora informa a raiz ausente sem encerrar com erro.
- Datas persistidas em JSON são normalizadas em UTC entre Windows PowerShell 5.1 e PowerShell 7, independentemente da cultura do sistema.
- Teste do listener tolera a inicialização mais lenta de runners limpos sem reduzir a validação do endpoint.

## Marco de produção local — 2026-11-18

### Adicionado

- CLI unificada para diagnóstico, detecção, cache, downloads, saves, biblioteca, Host e MiSTer.
- Save Guardian com manifesto de três vias, conflitos, locks, fila offline e versões restauráveis.
- Catálogo incremental, playlists idempotentes, multidisco e reparo conservador de thumbnails.
- Host privado autenticado para até cinco convidados, convites de uso único e isolamento de saves.
- Adaptador MiSTer isolado com compatibilidade explícita e verificação SHA-256.
- Instalador com prévia, confirmação e backup; empacotamento sanitizado com manifesto.

### Corrigido

- Mapeamento de Wii U preservado como Cemu standalone em vez de core RetroArch inexistente.
- Conflito falso com sincronização nativa do RetroArch.
- Sucesso falso de desidratação quando o provedor não altera o estado do arquivo.
- Resíduos temporários no empacotamento e ação incompatível no menu de contexto.
- Caminhos de saves e savestates do RetroArch para o diretório autorizado no disco de dados.

### Validado

- 45 testes automatizados aprovados em fixtures isoladas.
- `doctor --json` com 45/45 cores e seis mapeamentos standalone detectados no ambiente de referência.
- DPAPI e round-trip versionado de save sintético no Windows.
- Cache oficial do Google Drive para Desktop migrado para o disco de dados e unidade virtual remontada.

### Limites conhecidos

- A expulsão física exatamente após três dias depende de uma interface suportada do provedor, não disponível no volume virtual observado.
- Host/Client entre dois PCs e transferência/save em MiSTer físico ainda exigem homologação com o equipamento correspondente.
