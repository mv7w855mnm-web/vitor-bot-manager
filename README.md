# Vitor Bot Manager

Aplicativo nativo de iPhone (iOS 16+), escrito em SwiftUI, sem dependências externas.

## Teste sem alterar seus bots
O aplicativo inicia em modo demonstração, com dados fictícios. Explore Início, Bots, Logs e Ajustes; teste iniciar, parar e reiniciar.

## Conectar um bot
1. No painel de hospedagem compatível com a API Client Pterodactyl, crie uma chave pessoal em API Credentials / API Keys. Use permissões mínimas e nunca use o token do Discord.
2. No app, abra Bots > +. Informe nome, URL HTTPS do painel, ID do servidor (o identificador da URL do painel), chave Client e limites de CPU/RAM.
3. Toque em Testar e adicionar. O teste usa apenas a consulta de recursos; não envia comandos.
4. O app consulta recursos a cada 20 segundos enquanto aberto. Comandos de energia exigem confirmação. O console usa WSS e credenciais temporárias da API. Chaves ficam no Keychain do aparelho. Remover uma conexão apaga sua chave local e não desliga o processo.

O estado **Online** significa processo ativo no painel, não confirmação da conexão de voz no Discord. A reconexão de chamada só aparece se um comando compatível, já implementado pelo bot, for configurado. Avisos locais dependem de autorização e monitoramento em primeiro plano; não há push remoto nem monitoramento 24h em background. O painel deve aceitar API Client e console WSS; não há compatibilidade confirmada com hospedagens específicas.

## IPA com GitHub Actions
Abra Actions > Compilar IPA > execução mais recente > Artifacts > VitorBotManager-IPA. Extraia o ZIP; nele está VitorBotManager.ipa, intencionalmente não assinado.

No Windows, abra Sideloadly, selecione o iPhone e IPA, autentique sua Apple ID pelo fluxo oficial do Sideloadly e clique em Start. No iPhone, siga as instruções de confiança e Modo Desenvolvedor se solicitadas. A assinatura gratuita tem limitações e pode precisar de renovação. Este projeto não coleta Apple ID, senha ou tokens.

## Desenvolvimento
Abra VitorBotManager.xcodeproj em Xcode ou execute o workflow. Para usar no seu próprio iPhone via Xcode, configure a sua equipe e assinatura no target.

O código não possui credenciais. As configurações reais de hospedagem são inseridas no dispositivo. Nenhum bot existente foi alterado.
