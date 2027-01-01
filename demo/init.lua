-- Neovim config for the demo recordings (demo/record.sh). It runs differ.nvim with the mock
-- provider and a scripted answer, so the recording needs no AI login and is the same every time.
-- DEMO_LANG=ja switches the answer to Japanese.
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
vim.opt.rtp:prepend(root)

vim.o.number = true
vim.o.signcolumn = "yes"
vim.o.cursorline = true
vim.o.laststatus = 3
vim.o.showtabline = 0
vim.o.swapfile = false
vim.o.shadafile = "NONE"
vim.o.termguicolors = true
vim.o.wrap = false
vim.o.fillchars = "eob: ,lastline: "
vim.o.hlsearch = false
vim.o.statusline = " %{fnamemodify(bufname(), ':~:.')}%=%l:%c "
vim.o.shortmess = vim.o.shortmess .. "I"
vim.cmd.colorscheme("default")

local ja = vim.env.DEMO_LANG == "ja"
local function t(en, jp)
  return ja and jp or en
end

-- Each step points at lines found by a pattern, so the steps stay right when the sample changes.
local steps = {
  {
    "src/routes/orders.ts",
    "export async function placeOrder",
    4,
    t(
      "POST /orders lands here (server.ts routes it by method and path). Without customerId or items the request ends with 400 before anything is touched.",
      "POST /ordersはここに来る（server.tsがメソッドとパスで振り分け）。customerIdかitemsが無ければ、何も触らずに400で終わる。"
    ),
  },
  {
    "src/routes/orders.ts",
    "const reservation = await reserveStock",
    3,
    t(
      "Stock is reserved first. If any item is short the answer is 409, and no payment is attempted.",
      "最初に在庫を確保する。足りない商品があれば409を返し、決済には進まない。"
    ),
  },
  {
    "src/inventory/stock.ts",
    "export async function reserveStock",
    14,
    t(
      "One transaction: every product row is locked (FOR UPDATE), checked and decremented. The total comes from the prices, and a reservation row records what was taken, so it can be given back later.",
      "1つのトランザクションで、商品行をロック（FOR UPDATE）→ 在庫確認 → 減算。合計金額は価格から計算し、確保した内容をreservationsに記録する（あとで戻せるように）。"
    ),
  },
  {
    "src/payments/charge.ts",
    "export async function chargeCard",
    11,
    t(
      "The card is charged through the payment API. A declined card throws, which lands in the catch of placeOrder.",
      "決済APIでカードに課金する。拒否されると例外になり、placeOrderのcatchに飛ぶ。"
    ),
  },
  {
    "src/orders/repository.ts",
    "export async function saveOrder",
    13,
    t(
      'The order and its lines are written in their own transaction with status "placed".',
      '注文と明細を、別のトランザクションでstatus "placed"として保存する。'
    ),
  },
  {
    "src/routes/orders.ts",
    'await publish("order.placed"',
    1,
    t(
      "order.placed goes to every subscriber (bus.ts awaits them one by one), then the new order is returned with 201.",
      "order.placedを購読者に通知（bus.tsが順番にawaitする）し、作成した注文を201で返す。"
    ),
  },
  {
    "src/routes/orders.ts",
    "} catch (err) {",
    3,
    t(
      "Any failure after the reservation gives the stock back and answers 402.\n⚠ If saveOrder fails after chargeCard, the card stays charged: nothing refunds it.",
      "確保のあとで失敗すると在庫を戻して402を返す。\n⚠ chargeCardの後にsaveOrderが失敗すると、課金は返金されないまま残る。"
    ),
  },
}

local function find(file, pattern)
  for i, l in ipairs(vim.fn.readfile(file)) do
    if l:find(pattern, 1, true) then
      return i
    end
  end
  return 1
end

-- demo/changes.tape: a change is asked for, proposed in the code, applied, then committed.
local function change_response()
  return {
    message = t(
      "When saving the order fails after the charge, nothing refunds the card. These changes keep the payment outside the try block and refund it in the catch, with a new refundCharge in charge.ts.",
      "課金のあとで注文の保存に失敗しても、カードは返金されません。paymentをtryの外に出し、catchで返金するようにします（charge.tsにrefundChargeを追加）。"
    ),
    references = {},
    session_id = "demo",
    tools = { { name = "Read", path = "src/routes/orders.ts" }, { name = "Read", path = "src/payments/charge.ts" } },
    edits = {
      {
        file = "src/routes/orders.ts",
        description = t("keep the payment outside the try block", "paymentをtryの外で宣言する"),
        old_string = "  try {\n    const payment = await chargeCard(body.cardToken, reservation.total);",
        new_string = "  let payment: { id: string } | undefined;\n  try {\n    payment = await chargeCard(body.cardToken, reservation.total);",
      },
      {
        file = "src/routes/orders.ts",
        description = t(
          "refund the card when a later step fails",
          "後の処理が失敗したらカードを返金する"
        ),
        old_string = "  } catch (err) {\n    await releaseStock(reservation.id);",
        new_string = "  } catch (err) {\n    if (payment) await refundCharge(payment.id);\n    await releaseStock(reservation.id);",
      },
      {
        file = "src/routes/orders.ts",
        description = t("import refundCharge", "refundChargeをimport"),
        old_string = 'import { chargeCard } from "../payments/charge.js";',
        new_string = 'import { chargeCard, refundCharge } from "../payments/charge.js";',
      },
      {
        file = "src/payments/charge.ts",
        description = t("refundCharge: give a charge back", "refundCharge：課金を取り消す"),
        old_string = "  return (await res.json()) as { id: string };\n}",
        new_string = '  return (await res.json()) as { id: string };\n}\n\nexport async function refundCharge(paymentId: string) {\n  await fetch(`${API}/${paymentId}/refund`, { method: "POST" });\n}',
      },
    },
  }
end

local function commit_response()
  return {
    message = t(
      "fix(orders): refund the card when saving the order fails\n\nA failure after chargeCard gave the stock back but left the card\ncharged. Keep the payment outside the try block and refund it in the\ncatch, through the new refundCharge.",
      "fix(orders): 注文の保存に失敗したらカードを返金する\n\nchargeCardのあとで失敗すると、在庫は戻るのに課金は残っていた。\npaymentをtryの外に出し、catchで新しいrefundChargeを呼んで返金する。"
    ),
    references = {},
  }
end

local function response(request)
  if (request.prompt or ""):find("## Recent commits", 1, true) then
    return commit_response()
  end
  if vim.env.DEMO_SCENE == "changes" then
    return change_response()
  end
  local cwd = request.cwd or vim.fn.getcwd()
  local tour = {}
  for _, s in ipairs(steps) do
    local line = find(cwd .. "/" .. s[1], s[2])
    tour[#tour + 1] = { file = s[1], line = line, end_line = line + s[3] - 1, text = s[4] }
  end
  local function read(p)
    return { name = "Read", path = cwd .. "/" .. p }
  end
  return {
    message = t(
      "POST /orders checks the body, reserves stock in a locked transaction, charges the card, saves the order, publishes order.placed and answers 201. A failure gives the reservation back — but a charge is never refunded.",
      "POST /ordersは入力チェック → 在庫をロックして確保 → カード課金 → 注文保存 → order.placed通知 → 201の順に進む。失敗すると在庫は戻るが、課金は返金されない。"
    ),
    references = {},
    tour = tour,
    session_id = "demo",
    tools = {
      read("src/routes/orders.ts"),
      { name = "Grep", pattern = "reserveStock|chargeCard|saveOrder" },
      read("src/inventory/stock.ts"),
      read("src/payments/charge.ts"),
      read("src/orders/repository.ts"),
      read("src/events/bus.ts"),
    },
  }
end

require("differ").setup({
  ai = {
    provider = "mock",
    mock = { response = response, tool_delay_ms = 450, delay_ms = 45, words_per_tick = 2 },
  },
  ui = { chat_width = 56 },
})
