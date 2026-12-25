# C200 Vision — Central de Controle & Vigilância

Central moderna, leve e divertida para controlar a câmera **Tapo C200** (`192.168.15.113`) com:
- **Ao Vivo (MJPEG baixa latência)** + **Instantâneo** + **Controle PTZ (ONVIF)** + **Posições Favoritas**
- **Linha do Tempo estilo Google Fotos** com barra lateral arrastável (Time Scrubber) por dia/hora
- **Resumo de Vídeos com IA (Gemini)** + modo demonstração
- **Envio rápido** por WhatsApp, E-mail (SMTP ou nativo) e Share Sheet
- **Área de Configurações Guiada** (5 passos)
- **3 alvos no mesmo código Flutter**: iPhone (`ios`), Android (`android`) e SPA para GitHub Pages (`docs/` + workflow)

## 1. Rodar o Hub Local (Mac)
```bash
cd hub
npm install
npm start
```
O Hub lê automaticamente `~/c200.key` (linha 1: usuário, linha 2: senha) e sobe em `http://<SEU_IP_LAN>:8787`.

## 2. Instalar no iPhone conectado
```bash
cd app
flutter run --release -d 00008110-00044DAC0103801E
```

## 3. Gerar APK Android
```bash
cd app
flutter build apk --release
```

## 4. Publicar SPA no GitHub Pages
A pasta `docs/` já contém o build pronto (`index.html`), e `.github/workflows/pages.yml` faz deploy automático ao enviar para `main`.
No GitHub: **Settings → Pages → Source: GitHub Actions** (ou **Deploy from branch `main` / `/docs`**).
