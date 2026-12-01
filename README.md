# PROJETO_01 — Painel multimídia no iPad da HR-V

Atualizado em 01/12/2026: o projeto passou a ser **só para o iPad Pro 12,9" (1ª geração)**, com o 3D do carro na qualidade máxima.

## Objetivo
Usar o iPad como segunda tela multimídia na HR-V 2020 Touring, junto com o CarPlay:
- **CarPlay (iPhone + Carlinkit sem fio):** Google Maps.
- **iPad (app próprio):** carro 3D na garagem com os dados do motor (OBD-II), YouTube com pesquisa, Spotify, relógio e clima.

## Aparelhos
- **iPad Pro 12,9" (1ª geração), iPadOS 16.7:** é o iPad do projeto. Chip A9X, 4 GB de RAM, tela de 1366×1024 pontos.
- iPhone com iOS atual, ligado ao CarPlay pelo adaptador Carlinkit sem fio.
- PC com Windows. Não tem Mac.
- Adaptador OBD-II escolhido: **ELM327 v1.5 mini, Bluetooth 4.0 (BLE), compatível com iOS**.

O iPad Air 1 (iOS 12.5) e o iPad mini 4 (iPadOS 15) foram avaliados e **saíram do projeto**. O app agora exige iPadOS 16, então não instala mais neles.

Ao comprar o Pro usado: confirmar que saiu do iCloud (apagado na sua frente), bateria sem estufar, tela sem manchas e Bluetooth funcionando.

## Histórico das versões (o que foi encontrado)
| Arquivo | O que é | Situação |
|---|---|---|
| `painel_carro.py` **v21** | Painel completo: garagem 3D, cidade 3D do Google, ASCII, relógio em tela cheia, YouTube, Spotify | **Versão mais nova. É a base do app.** |
| `carro_hrv.glb` | Modelo 3D da HR-V (393 mil triângulos, com verniz) | Usado no app |
| `carro_hrv_maps.glb` | O mesmo modelo sem verniz, feito para o Google Maps 3D | Não é usado (o mapa saiu) |
| `Meu_HR-V_3D.html` | Visualizador só do carro (`/carro3d`) | Já está dentro do v21 |
| `Painel_do_carro_teste.html` | Versão de teste antiga, com mapa 2D | Substituída |
| `navegacao3d_iphone.html` | Navegação GPS 3D com Google Maps | Projeto à parte, não entra no painel |

## Decisões tomadas
- Jailbreak **descartado**: não deixa o iPad mais rápido e obriga a ligar o iPad no PC a cada reinício.
- O Google Maps fica no CarPlay. O modo "Rua" (cidade 3D, rota e tráfego) **saiu do painel do iPad**.
- O caminho é um **app próprio, sem jailbreak**: o GitHub Actions compila o app num Mac da nuvem, e o Sideloadly instala no iPad pelo PC. Com o Apple ID grátis, é preciso reinstalar a cada 7 dias.

## Como o app funciona
O app faz sozinho, dentro do iPad, o que o `painel_carro.py` fazia no iPhone:
- Um **servidor interno** (`ServidorLocal.swift`) abre o painel em `http://localhost:8080` e responde:
  - `/dados`: dados do carro. Quando o OBD-II está ao vivo, vêm do adaptador. Sem ele, são simulados, como no v21.
  - `/busca`: pesquisa de vídeos no YouTube sem chave de API, igual ao `buscar_youtube()` do v21.
  - `/spotinfo`: nome e capa de um link do Spotify.
  - `carro_hrv.glb` e `three/*.js`: o modelo e o three.js ficam **dentro do app**, então o 3D funciona sem internet.
- `OBDLeitor.swift` conversa direto com o ELM327 BLE: velocidade, rotação, temperatura, combustível, carga do motor e bateria.
- O app fica sempre em tela cheia e com a tela acesa, e o som continua tocando pelo Bluetooth.
- **3D completo, sem modo leve:** piso espelhado em 1024, quatro luzes com sombra (a de cima em 2048, as outras em 1024), 400 partículas de poeira e bordas suavizadas. Os números ficam no começo de `iniciarGaragem()` no `index.html`. Se ficar lento, é só baixar.
- **Layout para a tela de 12,9"** (`Web/index.html`):
  - Deitado (1366×1024): duas colunas, com relógio, velocidade, textos e botões grandes, e a busca do YouTube com 5 vídeos por linha.
  - Em pé (1024×1366): o carro em cima e a mídia embaixo, sem precisar rolar.

## O que tem nesta pasta
### app/ — app próprio para o iPad (suba esta pasta para o GitHub)
- `Web/index.html`: o painel v21 sem o Google Maps, feito para o iPad Pro 12,9".
- `Web/carro_hrv.glb` e `Web/three/`: o modelo 3D e o three.js r128.
- `Sources/`: código Swift (`AppDelegate`, `PainelViewController`, `ServidorLocal`, `OBDLeitor`).
- `.github/workflows/montar-app.yml`: a "receita" que gera o `PainelHRV.ipa`.
- O app **não tem nenhuma chave de API**, então pode ficar num repositório público.

### pwa/ — versão do iPhone (a-Shell), mantida como referência
- `painel_carro.py`: v21 original, com o modo Rua e o Google Maps. **Atenção:** tem a chave do Google Maps. Não suba para o GitHub público e restrinja a chave no Google Cloud.

## Limites conhecidos
- **Internet:** o Carlinkit ocupa o Wi-Fi do iPhone, então o hotspot por Wi-Fi não funciona junto. Use o hotspot por **Bluetooth**.
- **Som:** com o CarPlay ativo, a central provavelmente não aceita também o áudio Bluetooth do iPad. Ainda falta testar.
- **Spotify no painel:** sem login, toca só trechos de 30 segundos.
- **Apps oficiais:** o app do Spotify funciona no iPadOS 16.7. O app do YouTube já passou a exigir iOS 17, então no Pro só instala uma versão antiga. O painel não depende deles, porque usa o YouTube e o Spotify pela web.
- **Combustível (PID 012F):** muitos Honda não informam esse dado. Se não vier, o painel mostra "—".
- **Modelo 3D pesado (393 mil triângulos):** se o iPad ainda ficar lento, o próximo passo é gerar uma versão simplificada do .glb.
- **Calor:** iPad que fica no carro sofre com o sol. Bateria velha estufa mais rápido. Não deixe o iPad no painel com o carro parado ao sol.

## Pendências
1. Criar a conta no GitHub e um repositório **público** `painel-hrv`.
2. Subir o conteúdo da pasta `app/`, baixar o `PainelHRV.ipa` e instalar com o Sideloadly.
3. Quando o adaptador chegar: testar no iPhone com o inCarDoc ou o EOBD Facile e depois no app.
4. Testar o som do iPad pelo Bluetooth da central com o CarPlay ativo.
5. Medir o espaço no painel da HR-V e escolher um suporte firme para os 713 g do Pro 12,9".
