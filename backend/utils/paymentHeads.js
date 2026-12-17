/**
 * What a payment was for, and what is still due for each part of the fee:
 * school fees, lunch, bus and every item given to the student.
 *
 * The purpose is kept in the payment title, so no database change is needed:
 *   "1st", "2nd" ...      school fees, by installment
 *   "Lunch / Meals"       lunch
 *   "Bus / Transport"     bus
 *   "Item: Uniform (M)"   an inventory item
 */
const LUNCH_TITLE = "Lunch / Meals";
const BUS_TITLE = "Bus / Transport";
const ITEM_PREFIX = "Item: ";

const round = (n) => Math.round((n + Number.EPSILON) * 100) / 100;

const itemTitle = (inventory) =>
  `${ITEM_PREFIX}${(inventory?.itemName || "Inventory Item").trim()}${inventory?.size ? ` (${inventory.size})` : ""}`;

// "school" | "lunch" | "bus" | "item". Also understands titles typed or uploaded earlier.
function paymentKind(title) {
  const t = (title || "").toLowerCase();
  if (t.startsWith(ITEM_PREFIX.toLowerCase())) return "item";
  if (t.includes("lunch") || t.includes("meal")) return "lunch";
  if (/\bbus(?!iness)/.test(t) || t.includes("transport")) return "bus";
  if (/inventory|uniform|book|jersey/.test(t)) return "item";
  return "school";
}

/**
 * `student` needs `fees` and `studentInventory` with `inventory`.
 * Before payments were separated, one installment could cover everything. Whatever was paid
 * above the charge of one part is therefore used for the other parts, in the order shown,
 * so the dues always add up to the remaining balance.
 */
function getPaymentHeads(student, schoolFee) {
  const heads = [{ key: "school", label: "School Fees", charge: schoolFee || 0 }];
  if (student.lunchAccepted) heads.push({ key: "lunch", label: LUNCH_TITLE, charge: student.lunchPrice || 0 });
  if (student.busAccepted) heads.push({ key: "bus", label: BUS_TITLE, charge: student.busPrice || 0 });
  (student.studentInventory || []).forEach((given) => {
    const key = itemTitle(given.inventory);
    const same = heads.find((h) => h.key === key);
    if (same) same.charge += given.totalPrice || 0;
    else heads.push({ key, label: key.slice(ITEM_PREFIX.length), charge: given.totalPrice || 0 });
  });
  heads.forEach((h) => { h.paid = 0; });

  let extra = 0;
  (student.fees || []).forEach((fee) => {
    const kind = paymentKind(fee.title);
    const head = heads.find((h) => h.key === (kind === "item" ? fee.title : kind));
    if (head) head.paid += fee.amount || 0;
    else extra += fee.amount || 0;
  });
  heads.forEach((h) => {
    if (h.paid > h.charge) {
      extra += h.paid - h.charge;
      h.paid = h.charge;
    }
  });
  heads.forEach((h) => {
    const used = Math.min(extra, h.charge - h.paid);
    h.paid = round(h.paid + used);
    extra -= used;
    h.charge = round(h.charge);
    h.due = round(h.charge - h.paid);
  });
  return heads;
}

module.exports = { paymentKind, getPaymentHeads, LUNCH_TITLE, BUS_TITLE };
