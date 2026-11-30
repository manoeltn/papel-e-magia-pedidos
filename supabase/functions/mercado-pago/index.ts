// Pagamento pelo Mercado Pago · Papel & Magia
//
// Uma função só, com duas portas:
//  1. A página de pagamento (pedido/pagar.html) chama com {acao, cobranca}:
//     - "ver":    mostra valor, descrição e situação da cobrança
//     - "pix":    gera (ou reaproveita) o Pix com QR Code e copia e cola
//     - "cartao": gera (ou reaproveita) o link do Mercado Pago para pagar com cartão
//     - "status": confere no Mercado Pago se já foi pago
//  2. O Mercado Pago avisa aqui quando um pagamento muda (webhook, ?aviso=1).
//     A função não confia no aviso: busca o pagamento no Mercado Pago e só então registra.
//
// Segredos (Supabase > Edge Functions > Secrets): MP_ACCESS_TOKEN (obrigatório).
// SUPABASE_URL e SUPABASE_SERVICE_ROLE_KEY já existem em toda Edge Function.

const MP = "https://api.mercadopago.com";
const SITE = Deno.env.get("SITE_URL") ?? "https://manoeltn.github.io/papel-e-magia-pedidos/pedido/";
const SB_URL = Deno.env.get("SUPABASE_URL")!;
const SB_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const TOKEN = Deno.env.get("MP_ACCESS_TOKEN") ?? "";
const AVISO_URL = `${SB_URL}/functions/v1/mercado-pago?aviso=1`;

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...CORS, "Content-Type": "application/json" } });

class Aviso extends Error { constructor(msg: string, public status = 400) { super(msg); } }

// ---------- banco (só pelas funções feitas para esta Edge Function) ----------
async function rpc(nome: string, args: Record<string, unknown>) {
  const r = await fetch(`${SB_URL}/rest/v1/rpc/${nome}`, {
    method: "POST",
    headers: { apikey: SB_KEY, Authorization: `Bearer ${SB_KEY}`, "Content-Type": "application/json" },
    body: JSON.stringify(args),
  });
  const t = await r.text();
  if (!r.ok) throw new Error(`banco ${nome}: ${r.status} ${t}`);
  return t ? JSON.parse(t) : null;
}
type Cobranca = {
  id: string; tipo: string; valor: number; descricao: string; nome: string; email: string; protocolo: string;
  status: string; mp: Record<string, any>; pagamentos: any[]; criado_em: string;
};
const lerCobranca = (id: string) => rpc("mp_ler_cobranca", { cob: id }) as Promise<Cobranca | null>;
const guardar = (id: string, campos: Record<string, unknown>, email?: string) => rpc("mp_guardar", { cob: id, campos, email: email ?? null });

// ---------- Mercado Pago ----------
async function mp(caminho: string, init: RequestInit = {}, idem?: string) {
  if (!TOKEN) throw new Aviso("O pagamento online ainda não está ativado. Pague pelo Pix da loja.", 503);
  const headers: Record<string, string> = { Authorization: `Bearer ${TOKEN}`, "Content-Type": "application/json" };
  if (idem) headers["X-Idempotency-Key"] = idem;
  const r = await fetch(MP + caminho, { ...init, headers });
  const j = await r.json().catch(() => ({}));
  if (!r.ok) {
    console.error("Mercado Pago", caminho, r.status, JSON.stringify(j));
    throw new Aviso("O Mercado Pago não respondeu como esperado. Tente de novo em instantes.", 502);
  }
  return j;
}

// Registra no banco o que o Mercado Pago diz sobre um pagamento
async function registrar(pag: any) {
  const cob = String(pag.external_reference || "");
  if (!/^[0-9a-f]{36}$/.test(cob)) return { ok: false, motivo: "referência" };
  return rpc("mp_registrar", {
    cob,
    pag: {
      id: String(pag.id), status: pag.status, detalhe: pag.status_detail, valor: pag.transaction_amount,
      tipo: pag.payment_type_id, metodo: pag.payment_method_id, parcelas: pag.installments, em: pag.date_approved || pag.date_created,
    },
  });
}

function publico(c: Cobranca) {
  return {
    valor: Number(c.valor), descricao: c.descricao, protocolo: c.protocolo, tipo: c.tipo,
    nome: (c.nome || "").split(" ")[0], temEmail: !!c.email, status: c.status,
    pix: c.mp.pix && new Date(c.mp.pix.expira) > new Date() ? c.mp.pix : null,
  };
}

const emailOk = (e: string) => /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(e) && e.length <= 120;

async function pagina(body: any) {
  const id = String(body.cobranca || "");
  if (!/^[0-9a-f]{36}$/.test(id)) throw new Aviso("Link de pagamento inválido.", 404);
  let c = await lerCobranca(id);
  if (!c) throw new Aviso("Link de pagamento não encontrado.", 404);

  switch (body.acao) {
    case "ver":
      return publico(c);

    case "status": {
      if (c.status !== "pago") {
        // confere os pagamentos que já conhecemos (Pix gerado aqui, ou o que voltou do cartão)
        const ids = new Set<string>(c.pagamentos.filter(p => p.status !== "approved").map(p => String(p.id)));
        if (c.mp.pix?.id) ids.add(String(c.mp.pix.id));
        if (body.pagamento && /^\d{1,20}$/.test(String(body.pagamento))) ids.add(String(body.pagamento));
        for (const pid of [...ids].slice(0, 4)) {
          const pag = await mp(`/v1/payments/${pid}`).catch(() => null);
          if (pag && pag.external_reference === id) await registrar(pag);
        }
        c = (await lerCobranca(id))!;
      }
      return publico(c);
    }

    case "pix": {
      if (c.status === "pago") return publico(c);
      if (c.mp.pix && new Date(c.mp.pix.expira).getTime() - Date.now() > 10 * 60 * 1000) return publico(c);
      const email = String(body.email || c.email || "").trim().toLowerCase();
      if (!emailOk(email)) throw new Aviso("Informe seu e-mail para gerar o Pix.", 422);
      const expira = new Date(Date.now() + 24 * 60 * 60 * 1000);
      const pag = await mp("/v1/payments", {
        method: "POST",
        body: JSON.stringify({
          transaction_amount: Number(c.valor),
          description: c.descricao,
          payment_method_id: "pix",
          payer: { email, first_name: (c.nome || "").split(" ")[0] || undefined },
          external_reference: c.id,
          notification_url: AVISO_URL,
          date_of_expiration: expira.toISOString().replace("Z", "+00:00"),
          statement_descriptor: "PAPELEMAGIA",
        }),
      }, `pix-${c.id}-${Math.floor(Date.now() / 600000)}`);
      const td = pag.point_of_interaction?.transaction_data || {};
      if (!td.qr_code) throw new Aviso("Não consegui gerar o Pix agora. Tente o cartão ou fale com a loja.", 502);
      const pix = { id: String(pag.id), copia: td.qr_code, qr: td.qr_code_base64, expira: expira.toISOString() };
      await guardar(c.id, { pix }, email);
      await registrar(pag);
      return { ...publico({ ...c, mp: { ...c.mp, pix } }) };
    }

    case "cartao": {
      if (c.status === "pago") return publico(c);
      if (c.mp.cartao?.link) return { ...publico(c), link: c.mp.cartao.link };
      const volta = `${SITE}pagar.html?c=${c.id}`;
      const pref = await mp("/checkout/preferences", {
        method: "POST",
        body: JSON.stringify({
          items: [{ id: c.protocolo || c.id.slice(0, 8), title: c.descricao, quantity: 1, unit_price: Number(c.valor), currency_id: "BRL" }],
          payer: c.email ? { email: c.email } : undefined,
          external_reference: c.id,
          notification_url: AVISO_URL,
          back_urls: { success: volta, pending: volta, failure: volta },
          auto_return: "approved",
          payment_methods: { installments: 12, excluded_payment_types: [{ id: "ticket" }, { id: "atm" }] },
          statement_descriptor: "PAPELEMAGIA",
        }),
      }, `pref-${c.id}`);
      await guardar(c.id, { cartao: { id: pref.id, link: pref.init_point } });
      return { ...publico(c), link: pref.init_point };
    }
  }
  throw new Aviso("Ação inválida.");
}

// Aviso do Mercado Pago (webhook). Responde 200 rápido; erros ficam no log.
async function aviso(req: Request, url: URL) {
  let body: any = {};
  try { body = await req.json(); } catch { /* aviso antigo vem só na URL */ }
  const tipo = body.type || body.topic || url.searchParams.get("type") || url.searchParams.get("topic");
  const pid = String(body.data?.id || url.searchParams.get("data.id") || url.searchParams.get("id") || "");
  if (tipo !== "payment" || !/^\d{1,20}$/.test(pid)) return json({ ok: true, ignorado: true });
  const pag = await mp(`/v1/payments/${pid}`);
  const r = await registrar(pag);
  console.log("aviso", pid, pag.status, JSON.stringify(r));
  return json({ ok: true });
}

Deno.serve(async req => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "POST") return json({ erro: "Use POST" }, 405);
  const url = new URL(req.url);
  try {
    if (url.searchParams.get("aviso")) return await aviso(req, url);
    const body = await req.json().catch(() => ({}));
    return json(await pagina(body));
  } catch (e) {
    if (e instanceof Aviso) return json({ erro: e.message }, e.status);
    console.error(e);
    return json({ erro: "Algo deu errado. Tente de novo em instantes." }, 500);
  }
});
