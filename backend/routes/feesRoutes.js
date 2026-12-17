/* Fees Model */
const express = require("express");
const { PrismaClient } = require("@prisma/client");
const router = express.Router();
const ExcelJS = require("exceljs");

const path = require("path");
const prisma = new PrismaClient();
const { paymentKind, getPaymentHeads, LUNCH_TITLE, BUS_TITLE } = require("../utils/paymentHeads");

const formatMoney = (val) => (typeof val === 'number' ? val.toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 }) : val);


router.use(express.json());
router.use(express.urlencoded({ extended: true }));
router.use('/uploads', express.static(path.join(__dirname, 'uploads')));

// Autocomplete suggestions endpoint for student name search
router.get("/fees/suggestions", async (req, res) => {
  const { query, standard } = req.query;
  if (!query || !query.trim()) {
    return res.json([]);
  }
  try {
    const whereClause = {
      college: req.college,
      fullName: { contains: query.trim(), mode: 'insensitive' }
    };
    if (standard && standard.trim()) {
      whereClause.standard = standard.trim();
    }

    const students = await prisma.student.findMany({
      where: whereClause,
      select: {
        id: true,
        fullName: true,
        rollNo: true,
        standard: true,
        session: true
      },
      take: 15,
      orderBy: [{ fullName: 'asc' }, { id: 'desc' }]
    });

    res.json(students);
  } catch (error) {
    console.error("Error fetching fee suggestions:", error);
    res.status(500).json([]);
  }
});


// Get Fees Details with Lunch and Inventory Info
router.get("/fees/details", async (req, res) => {
    const { standard, roll_no, name } = req.query;
    const session = req.session;
    if (!standard && !roll_no && !name) {
      return res.status(400).json({ error: "Please provide standard, roll number, or student name." });
    }
  
    try {
      const whereClause = {
        session: session,
        college: req.college
      };
      if (standard && standard.trim()) {
        whereClause.standard = standard.trim();
      }
      if (roll_no && !isNaN(parseInt(roll_no))) {
        whereClause.rollNo = parseInt(roll_no);
      }
      if (name && name.trim()) {
        if (/^\d+$/.test(name.trim())) {
          whereClause.OR = [
            { rollNo: parseInt(name.trim()) },
            { fullName: { contains: name.trim(), mode: 'insensitive' } }
          ];
        } else {
          whereClause.fullName = {
            contains: name.trim(),
            mode: 'insensitive'
          };
        }
      }

      let result = await prisma.student.findFirst({
        where: whereClause,
        orderBy: { id: 'desc' },
        select: {
          id: true,
          fullName: true,
          rollNo: true,
          standard: true,
          session: true,
          scholarshipApplied: true,
          remark: true,
          lunchAccepted: true,
          lunchPrice: true,
          busAccepted: true,
          busStationId: true,
          busPrice: true,
          busStation: {
            select: {
              id: true,
              stationName: true,
              price: true,
            }
          },
          fees: {
            where :{

            },
            select: {
              title: true,
              amount: true,
              amountDate: true,
              admissionDate: true,
            },
          },
          studentInventory: {
            select: {
              inventory: {
                select: {
                  itemName: true,
                  size: true,
                  gender: true,
                  price: true,
                },
              },
              quantityPurchased: true,
              totalPrice: true,
            },
          },
        },
      });

      if (!result) {
        return res.status(404).json({ error: "Student not found in this academic session" });
      }

      let standardTotalFees = 0;
      if (result.standard) {
        try {
          const standardData = await prisma.standards.findFirst({
            where: { std: result.standard, college: req.college },
            select: { totalFees: true }
          });
          standardTotalFees = standardData?.totalFees || 0;
        } catch (e) {
          standardTotalFees = 0;
        }
      }

      // Format fee amounts and inventory prices for frontend display (readable strings)
      const formatted = {
        ...result,
        standardTotalFees,
        paymentHeads: getPaymentHeads(result, standardTotalFees),
        lunchPriceFormatted: formatMoney(result.lunchPrice ?? 700),
        busPriceFormatted: formatMoney(result.busPrice),
        fees: result.fees.map(f => ({
          ...f,
          amountFormatted: formatMoney(f.amount),
          amountDate: f.amountDate,
          admissionDate: f.admissionDate,
        })),
        studentInventory: result.studentInventory.map(si => ({
          ...si,
          totalPriceFormatted: formatMoney(si.totalPrice),
          inventory: {
            ...si.inventory,
            priceFormatted: formatMoney(si.inventory.price),
          }
        }))
      };

      res.status(200).json(formatted);
    } catch (error) {
      console.error("Error fetching fees details:", error);
      res.status(500).json({ error: "An error occurred" });
    }
  });
  
  // Get student fees details including lunch, bus, and inventory
  router.get("/feetable", async(req,res)=>{
    const { standard, id } = req.query;
    try{
      // allow lookup by `id` or by `standard` within current session
      const whereClause = id ? { id: parseInt(id) } : (standard ? { standard: standard.toString(), ...(req.session ? { session: req.session } : {}) } : {});

      const student = await prisma.student.findFirst({
        where: { ...whereClause, college: req.college },
        select: {
          id: true,
          fullName: true,
          rollNo: true,
          standard: true,
          session: true,
          scholarshipApplied: true,
          remark: true,
          lunchAccepted: true,
          lunchPrice: true,
          busAccepted: true,
          busStationId: true,
          busPrice: true,
          fees: {
            // no `title` filter — frontend provides `standard` or `id` to select student
            where: {},
            orderBy: [{ amountDate: "asc" }, { id: "asc" }],
            select: {
              title: true,
              amount: true,
              amountDate: true,
              admissionDate: true,
            },
          },
          studentInventory: {
            orderBy: { id: "asc" },
            select: {
              inventory: {
                select: {
                  itemName: true,
                  size: true,
                  gender: true,
                  price: true,
                },
              },
              quantityPurchased: true,
              totalPrice: true,
            },
          },
        },
      });
      
      if (!student) {
        return res.status(404).json({ error: "Student not found" });
      }

      // Fetch the standard to get totalFees. If the DB doesn't have the column (migration not applied),
      // catch the Prisma P2022 error and default to 0 so the endpoint remains functional.
      let standardTotalFees = 0;
      if (student.standard) {
        try {
          const standardData = await prisma.standards.findFirst({
            where: { std: student.standard, college: req.college },
            select: { totalFees: true }
          });
          standardTotalFees = standardData?.totalFees || 0;
        } catch (err) {
          // P2022: column does not exist on the DB side — default to 0 and log a warning
          if (err && err.code === 'P2022') {
            console.warn('Standards.totalFees column missing in DB; defaulting standardTotalFees to 0. Run Prisma migrations to add this column.');
            standardTotalFees = 0;
          } else {
            // rethrow unexpected errors
            throw err;
          }
        }
      }

      // Format amounts for display; default lunch price to 700 when missing
      const formattedStudent = {
        ...student,
        standardTotalFees: standardTotalFees,
        lunchPriceFormatted: formatMoney(student.lunchPrice ?? 700),
        busPriceFormatted: formatMoney(student.busPrice),
        fees: student.fees.map(f => ({ ...f, amountFormatted: formatMoney(f.amount) })),
        studentInventory: student.studentInventory.map(si => ({
          ...si,
          totalPriceFormatted: formatMoney(si.totalPrice),
          inventory: { ...si.inventory, priceFormatted: formatMoney(si.inventory.price) }
        }))
      };

      // Return array with single element for compatibility with existing frontend
      res.status(200).json([formattedStudent]);
    }catch(error){
      console.log(error);
      res.status(500).json({ error: "Failed to fetch fee details" });
    }
  })
  
  //Add Fees Details
  router.post("/fees/add", async (req, res) => {
    const { title, amount, amountDate, admissionDate, studentId } = req.body;
  
    if (!title || !amount || !amountDate || !studentId) {
      return res.status(400).json({ error: "Invalid data: Title, amount, amountDate, and studentId are required." });
    }
  
    const parsedAmount = parseFloat(amount);
    if (isNaN(parsedAmount) || parsedAmount <= 0) {
      return res.status(400).json({ error: "Installment amount must be greater than 0." });
    }

    try {
      // Fetch student to calculate combined total fees and remaining balance
      const student = await prisma.student.findUnique({
        where: { id: parseInt(studentId) },
        include: {
          fees: true,
          studentInventory: true
        }
      });

      if (!student) {
        return res.status(404).json({ error: "Student not found" });
      }

      // Standard base tuition fee
      let standardFee = 0;
      if (student.standard) {
        try {
          const stdData = await prisma.standards.findFirst({
            where: { std: student.standard, college: req.college },
            select: { totalFees: true }
          });
          standardFee = stdData?.totalFees || 0;
        } catch (e) {
          standardFee = 0;
        }
      }

      const mealsFee = student.lunchAccepted ? (student.lunchPrice || 0) : 0;
      const busFee = student.busAccepted ? (student.busPrice || 0) : 0;
      const inventoryFee = (student.studentInventory || []).reduce((sum, item) => sum + (item.totalPrice || 0), 0);
      const combinedTotal = standardFee + mealsFee + busFee + inventoryFee;

      const totalPaid = (student.fees || []).reduce((sum, f) => sum + (f.amount || 0), 0);
      const remaining = Math.max(0, combinedTotal - totalPaid);

      if (parsedAmount > (remaining + 0.01)) {
        return res.status(400).json({ 
          error: `Installment amount (K ${parsedAmount.toFixed(2)}) cannot exceed remaining balance of K ${remaining.toFixed(2)}.` 
        });
      }

      const fee = await prisma.fee.create({
        data: {
          title: title.trim(),
          amount: parsedAmount,
          amountDate: new Date(amountDate),
          admissionDate: admissionDate ? new Date(admissionDate) : new Date(),
          studentId: parseInt(studentId),
          college: req.college
        },
      });
  
      res.status(201).json(fee);
    } catch (error) {
      console.error("Error adding fee:", error);
      res.status(500).json({ error: "An error occurred while recording installment." });
    }
  });



  // Record one visit to the counter: school fees, lunch, bus and items, each with its own amount.
  // Either every line is saved or none.
  router.post("/fees/payments", async (req, res) => {
    const studentId = parseInt(req.body.studentId);
    const { amountDate, lines } = req.body;
    if (!studentId || !/^\d{4}-\d{2}-\d{2}$/.test(amountDate || "") || !Array.isArray(lines) || lines.length === 0) {
      return res.status(400).json({ error: "Enter the payment date and at least one amount." });
    }
    const refuse = (message) => Object.assign(new Error(message), { refused: true });

    try {
      const saved = await prisma.$transaction(async (tx) => {
        // Lock the student, so that a double click cannot record the same payment twice.
        await tx.$queryRaw`SELECT id FROM "Student" WHERE id = ${studentId} FOR UPDATE`;
        const student = await tx.student.findFirst({
          where: { id: studentId, college: req.college },
          include: { fees: { orderBy: { id: "asc" } }, studentInventory: { include: { inventory: true } } }
        });
        if (!student) throw refuse("Student not found");
        const standardData = await tx.standards.findFirst({ where: { std: student.standard, college: req.college } });
        const heads = getPaymentHeads(student, standardData?.totalFees || 0);

        const seen = new Set();
        const data = lines.map((line) => {
          const head = heads.find((h) => h.key === line.key);
          const amount = Math.round(Number(line.amount) * 100) / 100;
          if (!head || seen.has(line.key)) throw refuse("The fees of this student have changed. Search the student again.");
          seen.add(line.key);
          if (!(amount > 0)) throw refuse(`Enter a valid amount for ${head.label}.`);
          if (amount > head.due + 0.001) {
            throw refuse(`${head.label}: K ${amount.toFixed(2)} is more than the K ${head.due.toFixed(2)} still due.`);
          }
          let title = { lunch: LUNCH_TITLE, bus: BUS_TITLE }[head.key] || head.key;
          if (head.key === "school") {
            title = String(line.installment || "").trim();
            if (!title || paymentKind(title) !== "school") throw refuse("Select the installment for the school fees.");
            if (student.fees.some((f) => f.title === title)) throw refuse(`The ${title} installment is already recorded.`);
          }
          return {
            title,
            amount,
            amountDate: new Date(`${amountDate}T00:00:00.000Z`),
            admissionDate: student.fees[0]?.admissionDate || new Date(),
            studentId,
            college: req.college
          };
        });
        await tx.fee.createMany({ data });
        return data;
      });
      res.status(201).json({ count: saved.length, total: saved.reduce((sum, p) => sum + p.amount, 0) });
    } catch (error) {
      if (error.refused) return res.status(400).json({ error: error.message });
      console.error("Error recording payment:", error);
      res.status(500).json({ error: "The payment could not be saved." });
    }
  });

  router.get("/downloadfeedata", async (req, res) => {
    try {
      const session = req.session;
      const whereClause = { college: req.college };
      if (session) whereClause.session = session;

      const students = await prisma.student.findMany({
        where: whereClause,
        include: {
          fees: true,
          studentInventory: {
            include: { inventory: true }
          }
        },
        orderBy: [{ session: 'desc' }, { standard: 'asc' }, { rollNo: 'asc' }]
      });

      const standardsList = await prisma.standards.findMany({
        where: { college: req.college }
      });
      const stdFeeMap = new Map();
      standardsList.forEach(s => stdFeeMap.set(s.std, s.totalFees || 0));

      const workbook = new ExcelJS.Workbook();
      const worksheet = workbook.addWorksheet("All Student Fees");

      worksheet.columns = [
        { header: "Student ID", key: "id", width: 12 },
        { header: "Full Name", key: "fullName", width: 25 },
        { header: "Roll No", key: "rollNo", width: 12 },
        { header: "Division / Standard", key: "standard", width: 20 },
        { header: "Session", key: "session", width: 15 },
        { header: "Standard Total Fee", key: "standardTotalFee", width: 20 },
        { header: "Tuition Paid", key: "tuitionPaid", width: 15 },
        { header: "Lunch / Meals Fee", key: "lunchFee", width: 18 },
        { header: "Bus / Transport Fee", key: "busFee", width: 18 },
        { header: "Inventory Charges", key: "inventoryFee", width: 18 },
        { header: "Grand Total Fee", key: "grandTotal", width: 18 },
        { header: "Total Paid", key: "totalPaid", width: 15 },
        { header: "Remaining Balance", key: "remainingBalance", width: 18 },
        { header: "Scholarship", key: "scholarship", width: 15 },
        { header: "Remark", key: "remark", width: 25 },
        { header: "Lunch / Meals Paid", key: "lunchPaid", width: 18 },
        { header: "Bus / Transport Paid", key: "busPaid", width: 18 },
        { header: "Items Paid", key: "itemsPaid", width: 15 }
      ];

      students.forEach((s) => {
        const stdFee = stdFeeMap.get(s.standard) || 0;
        const paidFor = { school: 0, lunch: 0, bus: 0, item: 0 };
        (s.fees || []).forEach((f) => { paidFor[paymentKind(f.title)] += f.amount || 0; });
        const tuitionPaid = paidFor.school;
        const lunchFee = s.lunchAccepted ? (s.lunchPrice || s.lunchFee || 0) : 0;
        const busFee = s.busAccepted ? (s.busPrice || s.busFee || 0) : 0;
        const inventoryFee = (s.studentInventory || []).reduce((sum, si) => sum + (si.totalPrice || 0), 0);

        const grandTotal = stdFee + lunchFee + busFee + inventoryFee;
        const totalPaid = paidFor.school + paidFor.lunch + paidFor.bus + paidFor.item;
        const remainingBalance = Math.max(0, grandTotal - totalPaid);

        worksheet.addRow({
          id: s.id,
          fullName: s.fullName,
          rollNo: s.rollNo,
          standard: s.standard,
          session: s.session,
          standardTotalFee: stdFee,
          tuitionPaid: tuitionPaid,
          lunchFee: lunchFee,
          busFee: busFee,
          inventoryFee: inventoryFee,
          grandTotal: grandTotal,
          totalPaid: totalPaid,
          remainingBalance: remainingBalance,
          scholarship: s.scholarshipApplied ? "Yes" : "No",
          remark: s.remark || "",
          lunchPaid: paidFor.lunch,
          busPaid: paidFor.bus,
          itemsPaid: paidFor.item
        });
      });

      res.setHeader("Content-Type", "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet");
      res.setHeader("Content-Disposition", "attachment; filename=All_Students_Fees.xlsx");

      await workbook.xlsx.write(res);
      res.end();
    } catch (error) {
      console.error("Error generating student fees Excel file:", error);
      res.status(500).send("Failed to generate Excel file");
    }
  });

  // GET /reports/transactions - money received between two dates.
  // Items given to students are a charge, not a payment: they are already part of the
  // fee the student pays, so they are reported separately and never added to collections.
  router.get("/reports/transactions", async (req, res) => {
    try {
      const { startDate, endDate, category, standard } = req.query;
      const college = req.college;

      // Payment dates are stored as plain dates, so compare them as plain dates (UTC midnight).
      // Using local time here pulled in the previous day's payments.
      const amountDate = {};
      if (startDate) amountDate.gte = new Date(`${startDate}T00:00:00.000Z`);
      if (endDate) amountDate.lte = new Date(`${endDate}T00:00:00.000Z`);

      // Items are stored with a time, so use the local start and end of the day.
      const purchaseDate = {};
      if (startDate) purchaseDate.gte = new Date(`${startDate}T00:00:00.000`);
      if (endDate) purchaseDate.lte = new Date(`${endDate}T23:59:59.999`);

      const studentFilter = { college, ...(standard ? { standard } : {}) };

      const feesList = await prisma.fee.findMany({
        where: { college, amountDate, student: studentFilter },
        include: { student: true }
      });
      const inventoryList = await prisma.studentInventory.findMany({
        where: { purchaseDate, student: studentFilter },
        include: { inventory: true, student: true }
      });

      const studentInfo = (student) => ({
        studentId: student.id,
        studentName: student.fullName,
        rollNo: student.rollNo,
        standard: student.standard
      });
      const newestFirst = (a, b) => new Date(b.date) - new Date(a.date);

      const payments = feesList.map((f) => {
        const cat = { school: "Fees", lunch: "Lunch", bus: "Bus Transport", item: "Inventory" }[paymentKind(f.title)];
        return {
          id: `fee-${f.id}`,
          refNo: `TXN-FEE-${String(f.id).padStart(4, '0')}`,
          date: f.amountDate.toISOString(),
          ...studentInfo(f.student),
          category: cat,
          title: f.title || "Fee Installment",
          amount: f.amount || 0,
          status: "Paid"
        };
      }).sort(newestFirst);

      const itemsIssued = inventoryList.map((item) => ({
        id: `inv-${item.id}`,
        refNo: `ITEM-${String(item.id).padStart(4, '0')}`,
        date: item.purchaseDate.toISOString(),
        ...studentInfo(item.student),
        category: "Items Issued",
        title: `${item.inventory ? item.inventory.itemName : "Inventory Item"} (Qty: ${item.quantityPurchased})`,
        amount: item.totalPrice || 0,
        status: "Charged"
      })).sort(newestFirst);

      const sum = (list) => list.reduce((total, t) => total + t.amount, 0);
      const sumOf = (cat) => sum(payments.filter((t) => t.category === cat));

      let rows = payments;
      if (category === "Items Issued") rows = itemsIssued;
      else if (category && category.toLowerCase() !== "all") rows = payments.filter((t) => t.category === category);

      res.status(200).json({
        success: true,
        summary: {
          totalTransactions: payments.length,
          grandTotal: sum(payments),
          feesTotal: sumOf("Fees"),
          inventoryTotal: sumOf("Inventory"),
          lunchTotal: sumOf("Lunch"),
          busTotal: sumOf("Bus Transport"),
          itemsIssuedTotal: sum(itemsIssued)
        },
        transactions: rows,
        filteredCount: rows.length
      });
    } catch (error) {
      console.error("Error fetching transactions report:", error);
      res.status(500).json({ error: "Failed to fetch transactions report" });
    }
  });

  module.exports = router;