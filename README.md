# NuvClip

**Seu print, sem novela.**

NuvClip é um utilitário leve para Windows que permite capturar a tela, selecionar uma região retangular e salvar o recorte em PNG.

## Recursos

- Captura da tela pelo atalho global **Print Screen**.
- Seleção retangular diretamente na imagem capturada.
- Salvamento automático do recorte em PNG.
- Opções para salvar manualmente, limpar a seleção e fechar a janela.
- Ícone na bandeja do Windows, com opções para abrir, consultar instruções ou sair.
- Galeria de capturas recentes, com seleção e exclusão de vários arquivos.
- Interface escura com painéis de ferramentas e configurações.

## Requisitos

- Windows 10 ou Windows 11.
- Windows PowerShell 5.1.
- .NET Framework e Windows Forms disponíveis no Windows.

Não há dependências externas para instalar.

## Executar

1. Baixe ou clone este repositório.
2. Extraia os arquivos para uma pasta local.
3. Execute **Iniciar NuvClip.vbs**.

O NuvClip será iniciado em segundo plano e ficará disponível na bandeja do Windows. Pressione **Print Screen** para abrir uma captura e selecionar a área desejada.

Também é possível iniciar diretamente pelo PowerShell:

```powershell
powershell.exe -NoLogo -NoProfile -STA -ExecutionPolicy Bypass -File .\NuvClip.ps1
```

## Onde ficam as capturas

Os recortes são salvos na pasta `Prints`, localizada ao lado do programa. Essa pasta é criada e preenchida durante o uso.

## Estrutura do projeto

- `NuvClip.ps1` — aplicação principal e interface Windows Forms.
- `Iniciar NuvClip.vbs` — inicializador discreto.
- `NuvClip.ico` — ícone da aplicação.
- `NuvClip.png` — imagem da marca.

## Identidade

**NuvClip — Seu print, sem novela.**

© 2026 Andresa Emanuelle Menezes Silva Gaudêncio. Todos os direitos reservados.

Repositório: https://github.com/eiisrael/NuvClip
