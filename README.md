# Pedidos Volta às Aulas 2027 · Papel & Magia

App de pedidos da papelaria Papel & Magia (Rua Tabor, 456). Usado pelo Manoel e pela Paola, no computador e no celular.

## Como funciona

- **Site**: GitHub Pages, a partir da pasta raiz deste repositório.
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

Endereço: `https://manoeltn.github.io/papel-e-magia-pedidos/pedido/`

O cliente escolhe os produtos de cada criança, preenche os dados e a entrega, e envia.
O pedido cai na tabela `solicitacoes` pela função `enviar_pedido`, que confere os dados
e limita os envios (5 por WhatsApp por hora). Quem está fora da equipe não consegue ler nada.
No app, os pedidos novos aparecem no alto da aba Pedidos, com os botões "Criar pedido" e "Descartar".
Os preços usados no pedido são sempre os do catálogo do app, não os que o formulário mostrou.

Ao mudar o catálogo, atualize a lista de produtos nos dois lugares: `CATALOGO_PADRAO` em `index.html`
e `GRUPOS` em `pedido/index.html` (os ids precisam ser os mesmos).

## Pagamento pelo Mercado Pago

Depois de enviar o pedido, o cliente vai para `pedido/pagar.html?c=<código>` e paga por Pix (QR Code e copia e cola)
ou cartão (link do Mercado Pago, até 12x). Quando o pagamento é aprovado, o Mercado Pago avisa o Supabase e o app
mostra o pedido como pago sozinho.

- **Valor cobrado**: sempre calculado no banco (`privado.calcular_total`, tabela `privado.precos_formulario`),
  nunca pelo navegador. Retirada na loja: o total. Sedex e Uber Moto: só os produtos; o frete é cobrado depois
  pelo botão "Link de pagamento" no pedido.
- **Link de pagamento no app**: no detalhe do pedido, quando falta pagar algo, o botão gera um link do que falta
  (frete, pedido do WhatsApp ou do balcão) com a mensagem pronta para o WhatsApp.
- **Edge Function `mercado-pago`** (`supabase/functions/mercado-pago/`): gera o Pix e o link do cartão e recebe os avisos
  do Mercado Pago (`?aviso=1`). Ela não confia no aviso: consulta o pagamento no Mercado Pago antes de registrar.
- **Token**: `MP_ACCESS_TOKEN` fica só nos segredos do Supabase (Edge Functions > Secrets), nunca no repositório.
- **Tabela `cobrancas`**: uma linha por link de pagamento. Só a equipe lê; ninguém de fora escreve.

Ao mudar os preços do formulário, atualize também `privado.precos_formulario` no Supabase.
