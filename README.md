# C200 Vision — Central de Controle & Vigilância

Central moderna, leve e divertida para controlar câmeras **TP-Link Tapo C200** (e câmeras RTSP/ONVIF) no **iPhone**, **Android** e **Web (GitHub Pages)**.

## Links Rápidos

- **Web SPA (GitHub Pages):** https://neperz.github.io/c200/
- **Baixar APK Android (direto):** https://github.com/neperz/c200/releases/latest/download/C200-Vision-Android.apk
- **Todas as versões (Releases):** https://github.com/neperz/c200/releases

---

## Principais Recursos

- **Mosaico Multi-Câmeras (`1×1`, `2×2`, `3×3`)** + **Modo Monitor Geral (TV / Tela Cheia)**
- **Ao Vivo com Controle PTZ (ONVIF)**: deslize no vídeo para girar, segure as setas, posições favoritas e zoom
- **Falar com a Câmera**: botão **Segure para Falar** (microfone) + frases rápidas e texto-para-voz em português
- **Linha do Tempo estilo Google Fotos**: barra lateral arrastável por data/hora, filtros, seleção múltipla para enviar ou excluir em lote
- **Resumo com IA**:
  - **1 toque sem chave API**: envia foto + prompt pronto para **Gemini, ChatGPT, Claude** ou qualquer app de IA instalado no celular
  - **Automático via Gemini API** (opcional em Ajustes)
- **Gravação inteligente 24/7 no Mac**: modo **Somente Movimento** (padrão) ou **Contínuo 24/7**, salvando em pasta local, **Google Drive**, **OneDrive** ou **Pasta de Rede / Volume**
- **Acesso fora de casa**: túnel **Cloudflare HTTPS** protegido por Token de acesso

---

## 1. Instalar no Android (APK pronto)

1. No celular Android, baixe o APK direto:
   👉 **[Baixar C200-Vision-Android.apk](https://github.com/neperz/c200/releases/latest/download/C200-Vision-Android.apk)**
2. Toque no arquivo baixado e permita **"Instalar apps desconhecidos"** se o Android solicitar.
3. Abra o **C200 Vision**. Na mesma rede Wi-Fi do Hub, ele conecta automaticamente.

### Compilar o APK manualmente (opcional)
```bash
cd app
flutter pub get
flutter build apk --release
# Saída: app/build/app/outputs/flutter-apk/app-release.apk
```
Para instalar via USB com `adb`:
```bash
adb install -r app/build/app/outputs/flutter-apk/app-release.apk
```

---

## 2. Instalar no iPhone (iOS)

**Requisitos no Mac:** Xcode instalado, CocoaPods e Flutter.

1. Conecte o iPhone ao Mac (cabo ou Wi-Fi pareado no Xcode) e liste o ID do aparelho:
   ```bash
   flutter devices
   ```
2. Compile e instale em modo Release:
   ```bash
   cd app
   flutter pub get
   flutter build ios --release
   xcrun devicectl device install app --device <UDID_DO_IPHONE> build/ios/iphoneos/Runner.app
   ```
3. *(Opcional — embutir URL externa e token sem gravar no código):*
   ```bash
   flutter build ios --release \
     --dart-define=C200_REMOTE_URL=https://sua-url.trycloudflare.com \
     --dart-define=C200_HUB_TOKEN=seu_token_do_hub
   ```
4. Na primeira abertura no iPhone, se solicitado, confie no perfil de desenvolvedor em **Ajustes → Geral → VPN e Gerenciamento de Dispositivos** e permita acesso à **Rede Local** e **Microfone**.

---

## 3. Usar na Web (GitHub Pages ou Rede Local)

- **GitHub Pages (qualquer lugar):** abra https://neperz.github.io/c200/
  - Sem Hub conectado, funciona em **Modo Demonstração** interativo.
  - Para conectar à sua câmera real pelo GitHub Pages (HTTPS), informe a **URL Cloudflare HTTPS** e o **Token** em **Ajustes → Passo 1**.
- **Navegador na rede local (sem HTTPS):** abra `http://<IP_DO_MAC>:8787` (o próprio Hub serve a SPA).

### Publicar Web SPA no GitHub Pages
A pasta `docs/` contém o build pronto e `.github/workflows/pages.yml` automatiza novos deploys:
```bash
cd app
flutter build web --release --base-href "/c200/"
rm -rf ../docs && cp -R build/web ../docs && touch ../docs/.nojekyll
```

---

## 4. Configurar e Rodar o Hub Local (Mac)

O Hub conecta na Tapo C200 via **RTSP (`554`)**, **ONVIF PTZ (`2020`)** e **Alto-falante (`8800`)**, grava os clipes e fornece a API para o app.

### Pré-requisitos
```bash
brew install node ffmpeg cloudflared
```

### Credenciais da Câmera (`~/c200.key`)
Crie o arquivo `~/c200.key` fora do repositório (nunca faça commit dele) com 2 linhas:
```text
usuario_conta_camera
senha_conta_camera
```
*(Essa é a "Conta da Câmera" criada no app Tapo em Configurações da Câmera → Configurações Avançadas → Conta da Câmera.)*

### Iniciar o Hub
```bash
cd hub
npm install
npm run build
npm start
```
O Hub sobe em `http://localhost:8787` e no IP da sua rede local.

### Acesso Fora de Casa (Cloudflare Tunnel + Token)
1. Ao iniciar o Hub, um `accessToken` é gerado automaticamente em `hub/data/settings.json` (exigido para qualquer conexão externa — retorna `HTTP 401` sem token).
2. Inicie o túnel HTTPS:
   ```bash
   cloudflared tunnel --url http://127.0.0.1:8787
   ```
3. Copie a URL `https://....trycloudflare.com` e seu `accessToken` para **Ajustes → Passo 1** no app.

### Armazenamento (Local, Google Drive, OneDrive ou Rede)
Em **Ajustes → Passo 3**, escolha o destino de gravação (Local, Google Drive, OneDrive ou `/Volumes/...`), o modo (**Somente Movimento** ou **Contínuo 24/7**), sensibilidade e limite de retenção.

---

## Estrutura do Projeto

- `hub/` — Servidor local Node.js + TypeScript (RTSP/MJPEG, ONVIF PTZ, gravação por movimento, áudio bidirecional Tapo, IA Gemini, WhatsApp/SMTP)
- `app/` — Aplicativo Flutter multiplataforma (iOS, Android e Web)
- `docs/` — Build estático da Web SPA hospedado no GitHub Pages
- `.github/workflows/pages.yml` — Workflow de deploy automático para GitHub Pages

---

## 💖 Apoie o Projeto (Doação / Support)

O **C200 Vision** é um projeto independente e gratuito. Se ele ajudou você a monitorar suas câmeras com mais liberdade, considere apoiar com um café!

### 🇧🇷 Brasil — Pix (Chave Aleatória)

[![Apoiar via Pix](https://img.shields.io/badge/Apoiar%20via-PIX-32BCAD?style=for-the-badge&logo=pix&logoColor=white)](#-brasil--pix-chave-aleat%C3%B3ria)

```text
08614fb4-af0c-4026-b220-3829a9655013
```
*(Copie a chave acima no app do seu banco)*

### 🌍 Internacional — PayPal

[![PayPal](https://img.shields.io/badge/PayPal-neperz%40gmail.com-00457C?style=for-the-badge&logo=paypal&logoColor=white)](https://www.paypal.com/donate/?business=neperz@gmail.com&currency_code=USD)
