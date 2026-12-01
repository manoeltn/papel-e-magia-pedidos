# Pedidos Volta às Aulas 2027 · Papel & Magia

App de pedidos da papelaria Papel & Magia (Rua Tabor, 456). Usado pelo Manoel e pela Paola, no computador e no celular.

## Como funciona

- **Site**: GitHub Pages, a partir da pasta raiz deste repositório.
  App da equipe: `https://papelemagia.github.io/` (organização `papelemagia` no GitHub).
- **Dados e login**: Supabase (projeto `papel-e-magia-pedidos`, servidor em São Paulo).
  Só os e-mails da tabela `equipe` conseguem criar senha e ver os pedidos.
- **Instalar no celular**: abrir o endereço do app no navegador e escolher
  "Adicionar à tela de início" (iPhone: botão Compartilhar no Safari; Android: menu ⋮ no Chrome).

## Arquivos

| Arquivo | Para que serve |
| --- | --- |
| `index.html` | O app (mesmas telas e funções da versão 1.0) |
| `pedido/` | Formulário público de pedido para os clientes (sem login) |
| `nuvem.js` | Login e ligação com o banco de dados do Supabase |
| `config.js` | Endereço do Supabase e chave pública |
| `sw.js`, `manifest.webmanifest`, `icons/` | Instalação no celular e ícone com o logo |
| `vendor/` | Biblioteca do Supabase (supabase-js 2.45.4) |
| `supabase/migrations/` | Estrutura do banco de dados |

A chave em `config.js` é a chave pública do Supabase, feita para ficar no navegador.
Quem protege os dados são as regras do banco (RLS): sem login de alguém da equipe, nada é entregue.

## Formulário de pedido para clientes

Endereço: `https://papelemagia.github.io/pedido/`

Todos os caminhos do código são relativos, então o site funciona em qualquer endereço.
O endereço antigo (`manoeltn.github.io/papel-e-magia-pedidos/`) deixou de funcionar
quando o repositório foi para a organização `papelemagia`.

O cliente escolhe os produtos de cada criança, preenche os dados e a entrega, e envia.
O pedido cai na tabela `solicitacoes` pela função `enviar_pedido`, que confere os dados
e limita os envios (5 por WhatsApp por hora). Quem está fora da equipe não consegue ler nada.
No app, os pedidos novos aparecem no alto da aba Pedidos, com os botões "Criar pedido" e "Descartar".
Os preços usados no pedido são sempre os do catálogo do app, não os que o formulário mostrou.

Ao mudar o catálogo, atualize a lista de produtos nos dois lugares: `CATALOGO_PADRAO` em `index.html`
e `GRUPOS` em `pedido/index.html` (os ids precisam ser os mesmos).
