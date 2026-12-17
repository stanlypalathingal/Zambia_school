/* eslint-disable @typescript-eslint/no-explicit-any */
import { jsPDF } from "jspdf";
import { installmentLabel } from "./paymentLabel";

/**
 * The fee receipt: always ONE A4 page with two identical halves, one for the parent and one
 * for the school's audit file, and a cut line in the middle.
 *
 * It is a PDF because a Word file is laid out again by every computer and printer, which can
 * push the second half to another page. Here the lines are fitted to the space of half a page:
 * long lists go side by side in more columns, and only then get smaller.
 */

interface Line { label: string; date?: string; amount: number }

const PAGE_W = 210;
const HALF = 148.5;
const X = 12;
const W = PAGE_W - 2 * X;
const GAP = 3;
const BLUE: [number, number, number] = [30, 58, 138];
const GRID: [number, number, number] = [148, 163, 184];

const number = (n: number) => n.toLocaleString("en-US", { minimumFractionDigits: 2, maximumFractionDigits: 2 });
const money = (n: number) => `K ${number(n)}`;

// Dates are stored as yyyy-mm-dd; shown as dd/mm/yyyy without any time zone shift.
export const showDate = (value: any) => {
  const m = /^(\d{4})-(\d{2})-(\d{2})/.exec(String(value || ""));
  return m ? `${m[3]}/${m[2]}/${m[1]}` : "";
};

export function getReceiptLines(data: any) {
  const charges: Line[] = [{ label: "School Fees", amount: Number(data.standardTotalFees) || 0 }];
  if (data.lunchAccepted && data.lunchPrice > 0) charges.push({ label: "Lunch / Meals", amount: Number(data.lunchPrice) });
  if (data.busAccepted && data.busPrice > 0) charges.push({ label: "Bus / Transport", amount: Number(data.busPrice) });
  (data.studentInventory || []).forEach((item: any) => {
    const size = item.inventory?.size ? ` (${item.inventory.size})` : "";
    const quantity = item.quantityPurchased > 1 ? ` x ${item.quantityPurchased}` : "";
    charges.push({ label: `${item.inventory?.itemName || "Item"}${size}${quantity}`, amount: Number(item.totalPrice) || 0 });
  });
  const payments: Line[] = (data.fees || []).map((fee: any) => ({
    label: installmentLabel(fee.title),
    date: showDate(fee.amountDate),
    amount: Number(fee.amount) || 0,
  }));
  const total = (lines: Line[]) => lines.reduce((sum, l) => sum + l.amount, 0);
  const totalCharges = total(charges);
  const totalPaid = total(payments);
  return { charges, payments, totalCharges, totalPaid, balance: Math.max(0, totalCharges - totalPaid) };
}

// How many columns the charges and the payments get. One each, unless a list is long.
function chooseColumns(charges: number, payments: number) {
  const rows = (c: number, p: number) => Math.max(Math.ceil(charges / c), Math.ceil(payments / p), 1);
  if (rows(1, 1) <= 13) return { c: 1, p: 1, rows: rows(1, 1) };
  const best = [[1, 2], [2, 1]].map(([c, p]) => ({ c, p, rows: rows(c, p) })).sort((a, b) => a.rows - b.rows)[0];
  return best.rows <= 16 ? best : { c: 2, p: 2, rows: rows(2, 2) };
}

export function buildFeeReceiptPdf(data: any, studentName: string, schoolName: string, schoolAddress: string, today = new Date()) {
  const doc = new jsPDF({ unit: "mm", format: "a4" });
  const { charges, payments, totalCharges, totalPaid, balance } = getReceiptLines(data);
  const year = today.getFullYear();
  const receiptDate = `${String(today.getDate()).padStart(2, "0")}/${String(today.getMonth() + 1).padStart(2, "0")}/${year}`;

  const write = (value: string, x: number, y: number, size: number, o: { bold?: boolean; align?: "left" | "right" | "center"; max?: number; color?: [number, number, number] } = {}) => {
    doc.setFont("helvetica", o.bold ? "bold" : "normal");
    doc.setTextColor(...(o.color || ([17, 24, 39] as [number, number, number])));
    let s = size;
    doc.setFontSize(s);
    // A long name is set smaller so that it is never cut off.
    while (o.max && doc.getTextWidth(value) > o.max && s > 3) doc.setFontSize((s -= 0.25));
    doc.text(value, x, y, { align: o.align || "left", baseline: "middle" });
  };
  const box = (x: number, y: number, w: number, h: number, fill?: [number, number, number]) => {
    if (fill) doc.setFillColor(...fill);
    doc.rect(x, y, w, h, fill ? "FD" : "S");
  };

  // One list (charges or payments), in one or two columns, with its heading and total.
  const drawList = (x: number, y: number, width: number, columns: number, rows: number, rowH: number, font: number,
    title: string, lines: Line[], totalLabel: string, total: number, totalFill: [number, number, number], empty: string) => {
    const colW = width / columns;
    const amountW = Math.min(24, colW * 0.36);
    const dated = title.startsWith("PAYMENTS");
    const dateW = dated ? Math.min(20, colW * 0.28) : 0;
    const labelW = colW - amountW - dateW;
    for (let c = 0; c < columns; c++) {
      const cx = x + c * colW;
      box(cx, y, colW, 6, [212, 230, 241]);
      write(c === 0 ? title : `${title} (cont.)`, cx + 1.5, y + 3.1, 8, { bold: true, color: BLUE, max: labelW + dateW - (dated && columns === 1 ? dateW : 0) - 2 });
      if (dated && columns === 1) write("Date", cx + labelW + 1, y + 3.1, 8, { bold: true, color: BLUE });
      write("Amount (K)", cx + colW - 1.5, y + 3.1, 8, { bold: true, align: "right", color: BLUE, max: amountW - 2 });
      box(cx, y + 6, colW, rows * rowH);
      lines.slice(c * rows, (c + 1) * rows).forEach((line, i) => {
        const top = y + 6 + i * rowH;
        const mid = top + rowH / 2 + 0.1;
        doc.line(cx, top + rowH, cx + colW, top + rowH);
        write(line.label, cx + 1.5, mid, font, { max: labelW - 2 });
        if (line.date) write(line.date, cx + labelW + 1, mid, font, { max: dateW - 1.5 });
        write(number(line.amount), cx + colW - 1.5, mid, font, { align: "right", max: amountW - 2 });
      });
    }
    if (lines.length === 0) write(empty, x + 1.5, y + 6 + rowH / 2, font);
    const bottom = y + 6 + rows * rowH;
    box(x, bottom, width, 6.5, totalFill);
    write(totalLabel, x + 1.5, bottom + 3.4, 9, { bold: true });
    write(money(total), x + width - 1.5, bottom + 3.4, 9, { bold: true, align: "right" });
  };

  const drawCopy = (top: number, title: string) => {
    doc.setDrawColor(...GRID);
    doc.setLineWidth(0.2);
    write(schoolName, PAGE_W / 2, top + 10, 14, { bold: true, align: "center", color: BLUE, max: W });
    write(schoolAddress, PAGE_W / 2, top + 15.5, 8.5, { align: "center", color: [71, 85, 105], max: W });
    write(`FEE RECEIPT - ${title}`, PAGE_W / 2, top + 20.5, 10, { bold: true, align: "center", color: BLUE });

    let y = top + 24.5;
    const half = W / 2;
    [
      ["Student Name", studentName || "N/A", "Receipt No", `REC-${data.id}-${year}`],
      ["Class", String(data.standard || "N/A"), "Receipt Date", receiptDate],
      ["Roll No", `${data.rollNo ?? "N/A"}   (Admission No: ${data.id ?? "N/A"})`, "Academic Year", String(data.session || year)],
    ].forEach((cells) => {
      [0, 1].forEach((side) => {
        const x = X + side * half;
        box(x, y, 27, 5.6, [232, 240, 250]);
        box(x + 27, y, half - 27, 5.6);
        write(cells[side * 2], x + 1.5, y + 2.9, 8.5, { bold: true });
        write(cells[side * 2 + 1], x + 28.5, y + 2.9, 8.5, { max: half - 30 });
      });
      y += 5.6;
    });
    y += 3;

    // From here to the balance line there is a fixed space; the rows share it.
    const { c, p, rows } = chooseColumns(charges.length, payments.length);
    const space = top + HALF - 30 - y - 12.5;
    const rowH = Math.min(5.6, space / rows);
    const font = Math.min(8.5, rowH * 1.75);
    const unit = (W - GAP) / (c + p);
    drawList(X, y, unit * c, c, rows, rowH, font, "CHARGES", charges, "Total Charges", totalCharges, [255, 243, 224], "");
    drawList(X + unit * c + GAP, y, unit * p, p, rows, rowH, font, "PAYMENTS RECEIVED", payments, "Total Paid", totalPaid, [232, 245, 233], "No payment received yet");
    y += 12.5 + rows * rowH + 2;

    box(X, y, W, 7.5, [255, 235, 238]);
    write("REMAINING BALANCE", X + 1.5, y + 3.9, 10.5, { bold: true, color: [185, 28, 28] });
    write(money(balance), X + W - 1.5, y + 3.9, 10.5, { bold: true, align: "right", color: [185, 28, 28] });

    write("Authorized Signature: ______________________", X, y + 18, 9);
    write("School Stamp", X + W, y + 18, 9, { align: "right", color: [100, 116, 139] });
  };

  drawCopy(0, "PARENT COPY");
  drawCopy(HALF, "SCHOOL COPY (AUDIT)");
  doc.setDrawColor(110, 110, 110);
  doc.setLineDashPattern([2, 2], 0);
  doc.line(6, HALF, PAGE_W - 6, HALF);
  return doc;
}
