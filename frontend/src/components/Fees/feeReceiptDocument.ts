/* eslint-disable @typescript-eslint/no-explicit-any */
import {
  AlignmentType, BorderStyle, Document, HeightRule, PageBreak, Paragraph, Table, TableCell,
  TableLayoutType, TableRow, TextRun, VerticalAlign, WidthType,
} from "docx";

/**
 * The fee receipt: one A4 page with two halves that carry exactly the same information,
 * one for the parent and one for the school's audit file, with a cut line in the middle.
 *
 * Left side: every charge (school fees, lunch, bus and each item given, such as a uniform).
 * Right side: every payment received, with its date.
 *
 * Long lists are set in smaller type. If they still cannot fit in half a page, each copy
 * gets a page of its own. Nothing is ever left out.
 */

interface Line { label: string; note?: string; amount: number }
interface Style { size: number; pad: number }

const BLUE = "1E3A8A";
const GRID = { style: BorderStyle.SINGLE, size: 4, color: "94A3B8" };
const NONE = { style: BorderStyle.NONE, size: 0, color: "FFFFFF" };
const GRID_ALL = { top: GRID, bottom: GRID, left: GRID, right: GRID };
const NONE_ALL = { top: NONE, bottom: NONE, left: NONE, right: NONE };

// A4, in twentieths of a point
const PAGE = { width: 11906, height: 16838 };
const MARGIN = { x: 560, y: 340 };
const FULL = PAGE.width - 2 * MARGIN.x;
const HALF_HEIGHT = 8000;
const GAP = 200;
const SIDE = (FULL - GAP) / 2;
const AMOUNT = 1350;

// From normal to small type. `lines` is how many lines of the two lists fit in half a page.
const STYLES: (Style & { lines: number })[] = [
  { size: 18, pad: 35, lines: 12 },
  { size: 16, pad: 18, lines: 16 },
  { size: 14, pad: 6, lines: 20 },
];

const money = (n: number) =>
  `K ${n.toLocaleString("en-US", { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`;

// Dates are stored as yyyy-mm-dd; shown as dd/mm/yyyy without any time zone shift.
const showDate = (value: any) => {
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
    label: /^\d+(st|nd|rd|th)$/i.test((fee.title || "").trim()) ? `${fee.title.trim()} Installment` : fee.title || "Payment",
    note: showDate(fee.amountDate),
    amount: Number(fee.amount) || 0,
  }));

  const total = (lines: Line[]) => lines.reduce((sum, l) => sum + l.amount, 0);
  const totalCharges = total(charges);
  const totalPaid = total(payments);
  return { charges, payments, totalCharges, totalPaid, balance: Math.max(0, totalCharges - totalPaid) };
}

export function buildFeeReceiptDocument(data: any, studentName: string, schoolName: string, schoolAddress: string, today = new Date()) {
  const { charges, payments, totalCharges, totalPaid, balance } = getReceiptLines(data);
  const year = today.getFullYear();
  const receiptDate = `${String(today.getDate()).padStart(2, "0")}/${String(today.getMonth() + 1).padStart(2, "0")}/${year}`;

  // How many printed lines a list needs at a given type size (long names wrap).
  const linesNeeded = (lines: Line[], size: number, labelWidth: number) => {
    const charsPerLine = Math.floor((labelWidth - 160) / (size * 5.2));
    return lines.reduce((sum, l) => sum + Math.max(1, Math.ceil(l.label.length / charsPerLine)), 0);
  };
  const chargeLabel = SIDE - AMOUNT;
  const dateWidth = 1250;
  const paymentLabel = SIDE - AMOUNT - dateWidth;
  const needs = (size: number) => Math.max(linesNeeded(charges, size, chargeLabel), linesNeeded(payments, size, paymentLabel));
  const fitting = STYLES.find((s) => needs(s.size) <= s.lines);
  const onePage = !!fitting;
  const style = fitting || STYLES[0];

  const text = (value: string, opts: any = {}) => new TextRun({ text: value, font: "Calibri", size: style.size, ...opts });
  const cell = (width: number, value: string, opts: { bold?: boolean; right?: boolean; fill?: string; color?: string; span?: number; size?: number } = {}) =>
    new TableCell({
      width: { size: width, type: WidthType.DXA },
      columnSpan: opts.span,
      borders: GRID_ALL,
      shading: opts.fill ? { fill: opts.fill } : undefined,
      verticalAlign: VerticalAlign.CENTER,
      margins: { top: style.pad, bottom: style.pad, left: 80, right: 80 },
      children: [new Paragraph({
        alignment: opts.right ? AlignmentType.RIGHT : AlignmentType.LEFT,
        children: [text(value, { bold: opts.bold, color: opts.color, ...(opts.size ? { size: opts.size } : {}) })],
      })],
    });
  const row = (children: TableCell[]) => new TableRow({ cantSplit: true, children });
  const table = (columnWidths: number[], rows: TableRow[], borders: any = undefined) =>
    new Table({
      layout: TableLayoutType.FIXED,
      width: { size: columnWidths.reduce((a, b) => a + b, 0), type: WidthType.DXA },
      columnWidths,
      borders,
      rows,
    });
  const layoutCell = (width: number, children: (Paragraph | Table)[], extra: any = {}) =>
    new TableCell({
      width: { size: width, type: WidthType.DXA },
      borders: NONE_ALL,
      margins: { top: 0, bottom: 0, left: 0, right: 0 },
      children,
      ...extra,
    });
  const gap = (height: number) => new Paragraph({ spacing: { before: 0, after: 0, line: height, lineRule: "exact" as any }, children: [] });
  const centered = (value: string, opts: any) =>
    new Paragraph({ alignment: AlignmentType.CENTER, spacing: { before: 0, after: 20 }, children: [text(value, opts)] });

  const copy = (title: string) => {
    const L = "E8F0FA";
    const d = [1300, FULL / 2 - 1300, 1500, FULL / 2 - 1500];
    const details = table(d, [
      ["Student Name", studentName || "N/A", "Receipt No", `REC-${data.id}-${year}`],
      ["Class", data.standard || "N/A", "Receipt Date", receiptDate],
      ["Roll No", `${data.rollNo ?? "N/A"}   (Admission No: ${data.id ?? "N/A"})`, "Academic Year", String(data.session || year)],
    ].map(([a, b, c, e]) => row([
      cell(d[0], a, { bold: true, fill: L }), cell(d[1], b),
      cell(d[2], c, { bold: true, fill: L }), cell(d[3], e),
    ])));

    // Same number of rows on both sides, so the two totals stand next to each other.
    const count = Math.max(charges.length, payments.length, 1);
    // Unused lines have no grid, so nothing can be written in afterwards.
    const blank = (width: number, span: number) => row([new TableCell({
      width: { size: width, type: WidthType.DXA },
      columnSpan: span,
      borders: { left: GRID, right: GRID, top: NONE, bottom: NONE },
      margins: { top: style.pad, bottom: style.pad, left: 80, right: 80 },
      children: [new Paragraph({ children: [text("\u00A0")] })],
    })]);
    const chargeTable = table([chargeLabel, AMOUNT], [
      row([cell(chargeLabel, "CHARGES", { bold: true, fill: "D4E6F1", color: BLUE }), cell(AMOUNT, "Amount", { bold: true, right: true, fill: "D4E6F1", color: BLUE })]),
      ...Array.from({ length: count }, (_, i) => {
        const line = charges[i];
        return line ? row([cell(chargeLabel, line.label), cell(AMOUNT, money(line.amount), { right: true })]) : blank(SIDE, 2);
      }),
      row([cell(chargeLabel, "Total Charges", { bold: true, fill: "FFF3E0" }), cell(AMOUNT, money(totalCharges), { bold: true, right: true, fill: "FFF3E0" })]),
    ]);
    const paymentTable = table([paymentLabel, dateWidth, AMOUNT], [
      row([
        cell(paymentLabel, "PAYMENTS RECEIVED", { bold: true, fill: "D4E6F1", color: BLUE }),
        cell(dateWidth, "Date", { bold: true, fill: "D4E6F1", color: BLUE }),
        cell(AMOUNT, "Amount", { bold: true, right: true, fill: "D4E6F1", color: BLUE }),
      ]),
      ...Array.from({ length: count }, (_, i) => {
        const line = payments[i];
        if (line) return row([cell(paymentLabel, line.label), cell(dateWidth, line.note || ""), cell(AMOUNT, money(line.amount), { right: true })]);
        if (i === 0) return row([cell(SIDE, "No payment received yet", { span: 3 })]);
        return blank(SIDE, 3);
      }),
      row([cell(paymentLabel + dateWidth, "Total Paid", { bold: true, fill: "E8F5E9", span: 2 }), cell(AMOUNT, money(totalPaid), { bold: true, right: true, fill: "E8F5E9" })]),
    ]);

    return [
      centered(schoolName, { bold: true, size: 26, color: BLUE }),
      centered(schoolAddress, { size: 16, color: "444444" }),
      centered(`FEE RECEIPT  -  ${title}`, { bold: true, size: 20, color: BLUE }),
      gap(80),
      details,
      gap(120),
      table([SIDE, GAP, SIDE], [new TableRow({
        children: [layoutCell(SIDE, [chargeTable, gap(20)]), layoutCell(GAP, [gap(20)]), layoutCell(SIDE, [paymentTable, gap(20)])],
      })], { ...NONE_ALL, insideHorizontal: NONE, insideVertical: NONE }),
      gap(80),
      table([FULL - 2400, 2400], [row([
        cell(FULL - 2400, "REMAINING BALANCE", { bold: true, fill: "FFEBEE", color: "C62828", size: 20 }),
        cell(2400, money(balance), { bold: true, right: true, fill: "FFEBEE", color: "C62828", size: 20 }),
      ])]),
      new Paragraph({
        spacing: { before: 620, after: 0 },
        tabStops: [{ type: "right" as any, position: FULL }],
        children: [text("Authorized Signature: ______________________", { size: 17 }), text("\tSchool Stamp", { size: 17, color: "555555" })],
      }),
    ];
  };

  const CUT = { style: BorderStyle.DASHED, size: 8, color: "777777" };
  const half = (children: (Paragraph | Table)[], position: "top" | "bottom") =>
    new TableRow({
      cantSplit: true,
      height: { value: HALF_HEIGHT, rule: HeightRule.ATLEAST },
      children: [layoutCell(FULL, children, {
        borders: { ...NONE_ALL, [position === "top" ? "bottom" : "top"]: CUT },
        margins: { top: position === "top" ? 0 : 260, bottom: 0, left: 0, right: 0 },
      })],
    });

  const parent = copy("PARENT COPY");
  const school = copy("SCHOOL COPY (AUDIT)");
  const children = onePage
    ? [table([FULL], [half(parent, "top"), half(school, "bottom")], { ...NONE_ALL, insideHorizontal: CUT, insideVertical: NONE }), gap(20)]
    : [...parent, new Paragraph({ children: [new PageBreak()] }), ...school];

  return new Document({
    sections: [{
      properties: {
        page: {
          size: PAGE,
          margin: { top: MARGIN.y, bottom: MARGIN.y, left: MARGIN.x, right: MARGIN.x, header: 0, footer: 0 },
        },
      },
      children,
    }],
  });
}
