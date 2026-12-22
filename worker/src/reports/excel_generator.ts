import type {
  EventRow,
  EventSource,
  GenerateReportRequestBody,
  ReportOptions,
  ReportPreset,
  ReportStats,
  ShiftSummaryItem,
} from '../types';
import { formatDuration, pairShifts, truncateToMinute } from '../status';

// ==========================================
// 1. Shift Pairing & Aggregation
// ==========================================

const WARSAW_DATE_FORMATTER = new Intl.DateTimeFormat('en-CA', {
  timeZone: 'Europe/Warsaw',
  year: 'numeric',
  month: '2-digit',
  day: '2-digit',
});

const WARSAW_TIME_FORMATTER = new Intl.DateTimeFormat('en-GB', {
  timeZone: 'Europe/Warsaw',
  hour: '2-digit',
  minute: '2-digit',
  hour12: false,
});

export function formatWarsawDate(date: Date): string {
  return WARSAW_DATE_FORMATTER.format(date);
}

export function formatWarsawTime(date: Date): string {
  return WARSAW_TIME_FORMATTER.format(date);
}

export function sanitizeFormulaCell(text?: string | null): string {
  if (!text) return '';
  const first = text.charAt(0);
  if (first === '=' || first === '+' || first === '-' || first === '@' || first === '\t' || first === '\r') {
    return `'${text}`;
  }
  return text;
}

function escapeXml(str: string): string {
  return str
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&apos;');
}

export function pairEventsIntoReportShifts(events: EventRow[]): ShiftSummaryItem[] {
  const sorted = [...events].sort((a, b) => {
    const occurredDiff =
      new Date(a.occurred_at_utc).getTime() - new Date(b.occurred_at_utc).getTime();
    if (occurredDiff !== 0) return occurredDiff;
    return (
      new Date(a.created_at_utc).getTime() - new Date(b.created_at_utc).getTime()
    );
  });

  return pairShifts(sorted).map(({ clockIn, clockOut, durationSeconds }) => {
    const inDate = truncateToMinute(clockIn.occurred_at_utc);
    const outDate = truncateToMinute(clockOut.occurred_at_utc);
    const durationMinutes = Math.floor(durationSeconds / 60);
    const hoursDecimal = Math.round((durationMinutes / 60) * 100) / 100;

    const dateStr = formatWarsawDate(inDate);
    const startTimeLocal = formatWarsawTime(inDate);
    const endTimeLocal = formatWarsawTime(outDate);

    return {
      date: dateStr,
      clockInUtc: inDate.toISOString(),
      clockOutUtc: outDate.toISOString(),
      startTimeLocal,
      endTimeLocal,
      durationMinutes,
      durationHoursDecimal: hoursDecimal,
      durationFormatted: formatDuration(durationSeconds),
      source: clockOut.source as EventSource,
      location: clockIn.location ?? 'remote',
    };
  });
}

export function computeReportStats(shifts: ShiftSummaryItem[]): ReportStats {
  if (shifts.length === 0) {
    return {
      totalHours: 0,
      totalHoursFormatted: '0h 0m',
      totalShifts: 0,
      totalDays: 0,
      averageShiftMinutes: 0,
      averageShiftFormatted: '0h 0m',
      longestShiftMinutes: 0,
      longestShiftFormatted: '0h 0m',
    };
  }

  const uniqueDays = new Set(shifts.map((s) => s.date)).size;
  const totalMinutes = shifts.reduce((acc, s) => acc + s.durationMinutes, 0);
  const totalHours = Math.round((totalMinutes / 60) * 100) / 100;
  const nonGhostShifts = shifts.filter((s) => s.durationMinutes >= 5);
  const avgMinutes =
    nonGhostShifts.length > 0
      ? Math.round(
          nonGhostShifts.reduce((acc, s) => acc + s.durationMinutes, 0) /
            nonGhostShifts.length
        )
      : 0;
  const longestMinutes = Math.max(...shifts.map((s) => s.durationMinutes));

  return {
    totalHours,
    totalHoursFormatted: formatDuration(totalMinutes * 60),
    totalShifts: shifts.length,
    totalDays: uniqueDays,
    averageShiftMinutes: avgMinutes,
    averageShiftFormatted: formatDuration(avgMinutes * 60),
    longestShiftMinutes: longestMinutes,
    longestShiftFormatted: formatDuration(longestMinutes * 60),
  };
}

// ==========================================
// 2. OpenXML Document Generators
// ==========================================

function buildContentTypesXml(hasCharts: boolean = true): string {
  let xml = `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
  <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
  <Default Extension="xml" ContentType="application/xml"/>
  <Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>
  <Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>
  <Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>`;

  if (hasCharts) {
    xml += `
  <Override PartName="/xl/drawings/drawing1.xml" ContentType="application/vnd.openxmlformats-officedocument.drawing+xml"/>
  <Override PartName="/xl/charts/chart1.xml" ContentType="application/vnd.openxmlformats-officedocument.drawingml.chart+xml"/>
  <Override PartName="/xl/charts/chart2.xml" ContentType="application/vnd.openxmlformats-officedocument.drawingml.chart+xml"/>`;
  }

  xml += `\n</Types>`;
  return xml;
}

function buildRelsXml(): string {
  return `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>
</Relationships>`;
}

function buildWorkbookRelsXml(): string {
  return `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>
  <Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>
</Relationships>`;
}

function buildWorksheetRelsXml(): string {
  return `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/drawing" Target="../drawings/drawing1.xml"/>
</Relationships>`;
}

function buildDrawingRelsXml(): string {
  return `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/chart" Target="../charts/chart1.xml"/>
  <Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/chart" Target="../charts/chart2.xml"/>
</Relationships>`;
}

function buildDrawingXml(): string {
  return `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<xdr:wsDr xmlns:xdr="http://schemas.openxmlformats.org/drawingml/2006/spreadsheetDrawing" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
  <xdr:twoCellAnchor>
    <xdr:from>
      <xdr:col>9</xdr:col>
      <xdr:colOff>0</xdr:colOff>
      <xdr:row>11</xdr:row>
      <xdr:rowOff>0</xdr:rowOff>
    </xdr:from>
    <xdr:to>
      <xdr:col>17</xdr:col>
      <xdr:colOff>0</xdr:colOff>
      <xdr:row>26</xdr:row>
      <xdr:rowOff>0</xdr:rowOff>
    </xdr:to>
    <xdr:graphicFrame macro="">
      <xdr:nvGraphicFramePr>
        <xdr:cNvPr id="2" name="Chart 1"/>
        <xdr:cNvGraphicFramePr/>
      </xdr:nvGraphicFramePr>
      <xdr:xfrm>
        <a:off x="0" y="0"/>
        <a:ext cx="0" cy="0"/>
      </xdr:xfrm>
      <a:graphic>
        <a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/chart">
          <c:chart xmlns:c="http://schemas.openxmlformats.org/drawingml/2006/chart" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" r:id="rId1"/>
        </a:graphicData>
      </a:graphic>
    </xdr:graphicFrame>
    <xdr:clientData/>
  </xdr:twoCellAnchor>
  <xdr:twoCellAnchor>
    <xdr:from>
      <xdr:col>9</xdr:col>
      <xdr:colOff>0</xdr:colOff>
      <xdr:row>27</xdr:row>
      <xdr:rowOff>0</xdr:rowOff>
    </xdr:from>
    <xdr:to>
      <xdr:col>17</xdr:col>
      <xdr:colOff>0</xdr:colOff>
      <xdr:row>42</xdr:row>
      <xdr:rowOff>0</xdr:rowOff>
    </xdr:to>
    <xdr:graphicFrame macro="">
      <xdr:nvGraphicFramePr>
        <xdr:cNvPr id="3" name="Chart 2"/>
        <xdr:cNvGraphicFramePr/>
      </xdr:nvGraphicFramePr>
      <xdr:xfrm>
        <a:off x="0" y="0"/>
        <a:ext cx="0" cy="0"/>
      </xdr:xfrm>
      <a:graphic>
        <a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/chart">
          <c:chart xmlns:c="http://schemas.openxmlformats.org/drawingml/2006/chart" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" r:id="rId2"/>
        </a:graphicData>
      </a:graphic>
    </xdr:graphicFrame>
    <xdr:clientData/>
  </xdr:twoCellAnchor>
</xdr:wsDr>`;
}

export function aggregateLocations(shifts: ShiftSummaryItem[]): { name: string; hours: number }[] {
  const map = new Map<string, number>();
  for (const s of shifts) {
    const loc = s.location || 'remote';
    const current = map.get(loc) ?? 0;
    map.set(loc, current + s.durationHoursDecimal);
  }
  return Array.from(map.entries())
    .map(([name, hours]) => ({ name, hours: Math.round(hours * 100) / 100 }))
    .sort((a, b) => b.hours - a.hours);
}

function buildDailyHoursChartXml(shifts: ShiftSummaryItem[]): string {
  const endRow = shifts.length + 1;
  const catPoints = shifts
    .map((s, idx) => `<c:pt idx="${idx}"><c:v>${escapeXml(s.date)}</c:v></c:pt>`)
    .join('');
  const valPoints = shifts
    .map((s, idx) => `<c:pt idx="${idx}"><c:v>${s.durationHoursDecimal.toFixed(2)}</c:v></c:pt>`)
    .join('');

  return `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<c:chartSpace xmlns:c="http://schemas.openxmlformats.org/drawingml/2006/chart" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
  <c:chart>
    <c:title>
      <c:tx>
        <c:rich>
          <a:bodyPr/>
          <a:lstStyle/>
          <a:p>
            <a:pPr>
              <a:defRPr sz="1200" b="1"/>
            </a:pPr>
            <a:r>
              <a:rPr lang="en-US" b="1"/>
              <a:t>Daily Work Hours</a:t>
            </a:r>
          </a:p>
        </c:rich>
      </c:tx>
      <c:layout/>
      <c:overlay val="0"/>
    </c:title>
    <c:plotArea>
      <c:layout/>
      <c:barChart>
        <c:barDir val="col"/>
        <c:grouping val="clustered"/>
        <c:varyColors val="0"/>
        <c:ser>
          <c:idx val="0"/>
          <c:order val="0"/>
          <c:tx>
            <c:strRef>
              <c:strCache>
                <c:ptCount val="1"/>
                <c:pt idx="0"><c:v>Hours</c:v></c:pt>
              </c:strCache>
            </c:strRef>
          </c:tx>
          <c:spPr>
            <a:solidFill>
              <a:srgbClr val="0F766E"/>
            </a:solidFill>
            <a:ln>
              <a:solidFill>
                <a:srgbClr val="0D9488"/>
              </a:solidFill>
            </a:ln>
          </c:spPr>
          <c:cat>
            <c:strRef>
              <c:f>&apos;Work Hours&apos;!$A$2:$A$${endRow}</c:f>
              <c:strCache>
                <c:ptCount val="${shifts.length}"/>
                ${catPoints}
              </c:strCache>
            </c:strRef>
          </c:cat>
          <c:val>
            <c:numRef>
              <c:f>&apos;Work Hours&apos;!$E$2:$E$${endRow}</c:f>
              <c:numCache>
                <c:formatCode>0.00</c:formatCode>
                <c:ptCount val="${shifts.length}"/>
                ${valPoints}
              </c:numCache>
            </c:numRef>
          </c:val>
        </c:ser>
        <c:gapWidth val="150"/>
        <c:axId val="1001"/>
        <c:axId val="1002"/>
      </c:barChart>
      <c:catAx>
        <c:axId val="1001"/>
        <c:scaling>
          <c:orientation val="minMax"/>
        </c:scaling>
        <c:delete val="0"/>
        <c:axPos val="b"/>
        <c:tickLblPos val="nextTo"/>
        <c:crossAx val="1002"/>
        <c:crosses val="autoZero"/>
        <c:auto val="1"/>
        <c:lblAlgn val="ctr"/>
        <c:lblOffset val="100"/>
      </c:catAx>
      <c:valAx>
        <c:axId val="1002"/>
        <c:scaling>
          <c:orientation val="minMax"/>
        </c:scaling>
        <c:delete val="0"/>
        <c:axPos val="l"/>
        <c:majorGridlines/>
        <c:numFmt formatCode="0.00" sourceLinked="0"/>
        <c:tickLblPos val="nextTo"/>
        <c:crossAx val="1001"/>
        <c:crosses val="autoZero"/>
        <c:crossBetween val="between"/>
      </c:valAx>
    </c:plotArea>
    <c:legend>
      <c:legendPos val="b"/>
      <c:layout/>
      <c:overlay val="0"/>
    </c:legend>
    <c:plotVisOnly val="1"/>
  </c:chart>
</c:chartSpace>`;
}

function buildLocationChartXml(locations: { name: string; hours: number }[], startRow: number): string {
  const endRow = startRow + locations.length - 1;
  const catPoints = locations
    .map((l, idx) => `<c:pt idx="${idx}"><c:v>${escapeXml(l.name)}</c:v></c:pt>`)
    .join('');
  const valPoints = locations
    .map((l, idx) => `<c:pt idx="${idx}"><c:v>${l.hours.toFixed(2)}</c:v></c:pt>`)
    .join('');

  return `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<c:chartSpace xmlns:c="http://schemas.openxmlformats.org/drawingml/2006/chart" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
  <c:chart>
    <c:title>
      <c:tx>
        <c:rich>
          <a:bodyPr/>
          <a:lstStyle/>
          <a:p>
            <a:pPr>
              <a:defRPr sz="1200" b="1"/>
            </a:pPr>
            <a:r>
              <a:rPr lang="en-US" b="1"/>
              <a:t>Location Breakdown</a:t>
            </a:r>
          </a:p>
        </c:rich>
      </c:tx>
      <c:layout/>
      <c:overlay val="0"/>
    </c:title>
    <c:plotArea>
      <c:layout/>
      <c:doughnutChart>
        <c:varyColors val="1"/>
        <c:ser>
          <c:idx val="0"/>
          <c:order val="0"/>
          <c:tx>
            <c:strRef>
              <c:strCache>
                <c:ptCount val="1"/>
                <c:pt idx="0"><c:v>Location</c:v></c:pt>
              </c:strCache>
            </c:strRef>
          </c:tx>
          <c:cat>
            <c:strRef>
              <c:f>&apos;Work Hours&apos;!$J$${startRow}:$J$${endRow}</c:f>
              <c:strCache>
                <c:ptCount val="${locations.length}"/>
                ${catPoints}
              </c:strCache>
            </c:strRef>
          </c:cat>
          <c:val>
            <c:numRef>
              <c:f>&apos;Work Hours&apos;!$K$${startRow}:$K$${endRow}</c:f>
              <c:numCache>
                <c:formatCode>0.00</c:formatCode>
                <c:ptCount val="${locations.length}"/>
                ${valPoints}
              </c:numCache>
            </c:numRef>
          </c:val>
          <c:holeSize val="55"/>
        </c:ser>
        <c:firstSliceAng val="0"/>
        <c:holeSize val="55"/>
      </c:doughnutChart>
    </c:plotArea>
    <c:legend>
      <c:legendPos val="r"/>
      <c:layout/>
      <c:overlay val="0"/>
    </c:legend>
    <c:plotVisOnly val="1"/>
  </c:chart>
</c:chartSpace>`;
}

function buildWorkbookXml(sheetName: string = 'Work Hours Log'): string {
  return `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
  <sheets>
    <sheet name="${escapeXml(sheetName)}" sheetId="1" r:id="rId1"/>
  </sheets>
</workbook>`;
}

function buildStylesXml(): string {
  return `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
  <fonts count="4">
    <font><name val="Calibri"/><sz val="11"/></font>
    <font><b/><name val="Calibri"/><sz val="11"/><color rgb="FFFFFFFF"/></font>
    <font><b/><name val="Calibri"/><sz val="11"/><color rgb="FF0F172A"/></font>
    <font><i/><name val="Calibri"/><sz val="10"/><color rgb="FF64748B"/></font>
  </fonts>
  <fills count="4">
    <fill><patternFill patternType="none"/></fill>
    <fill><patternFill patternType="gray125"/></fill>
    <fill><patternFill patternType="solid"><fgColor rgb="FF0F766E"/></patternFill></fill>
    <fill><patternFill patternType="solid"><fgColor rgb="FFF1F5F9"/></patternFill></fill>
  </fills>
  <borders count="2">
    <border><left/><right/><top/><bottom/></border>
    <border>
      <left style="thin"><color rgb="FFCBD5E1"/></left>
      <right style="thin"><color rgb="FFCBD5E1"/></right>
      <top style="thin"><color rgb="FFCBD5E1"/></top>
      <bottom style="thin"><color rgb="FFCBD5E1"/></bottom>
    </border>
  </borders>
  <cellStyleXfs count="1">
    <xf numFmtId="0" fontId="0" fillId="0" borderId="0"/>
  </cellStyleXfs>
  <cellXfs count="6">
    <!-- 0: Standard Body -->
    <xf numFmtId="0" fontId="0" fillId="0" borderId="1" applyBorder="1"/>
    <!-- 1: Header: bold white on teal fill, centered -->
    <xf numFmtId="0" fontId="1" fillId="2" borderId="1" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1"><alignment horizontal="center" vertical="center"/></xf>
    <!-- 2: Total row: bold dark on light slate fill -->
    <xf numFmtId="0" fontId="2" fillId="3" borderId="1" applyFont="1" applyFill="1" applyBorder="1"/>
    <!-- 3: Number 0.00 right-aligned -->
    <xf numFmtId="2" fontId="0" fillId="0" borderId="1" applyNumberFormat="1" applyBorder="1"><alignment horizontal="right"/></xf>
    <!-- 4: Center aligned text (Date, Time, Duration) -->
    <xf numFmtId="0" fontId="0" fillId="0" borderId="1" applyBorder="1" applyAlignment="1"><alignment horizontal="center"/></xf>
    <!-- 5: Total number 0.00 bold right-aligned on light slate fill -->
    <xf numFmtId="2" fontId="2" fillId="3" borderId="1" applyFont="1" applyFill="1" applyNumberFormat="1" applyBorder="1"><alignment horizontal="right"/></xf>
  </cellXfs>
</styleSheet>`;
}

function getColLetter(colIdx: number): string {
  let temp = colIdx;
  let letter = '';
  while (temp >= 0) {
    letter = String.fromCharCode((temp % 26) + 65) + letter;
    temp = Math.floor(temp / 26) - 1;
  }
  return letter;
}

export function buildWorksheetXml(
  shifts: ShiftSummaryItem[],
  stats: ReportStats,
  _preset: ReportPreset = 'full',
  _options: ReportOptions = {}
): string {
  // Excel reports always include all fields and summary statistics
  const table1Cols: { label: string; width: number }[] = [
    {
      label: 'Date',
      width: Math.max(14, ...shifts.map((s) => s.date.length), 4) + 2,
    },
    { label: 'Start Time', width: 13 },
    { label: 'End Time', width: 13 },
    {
      label: 'Duration',
      width: Math.max(12, ...shifts.map((s) => s.durationFormatted.length), stats.totalHoursFormatted.length, 8) + 4,
    },
    {
      label: 'Hours',
      width: 10,
    },
    {
      label: 'Location',
      width: 14,
    },
    {
      label: 'Source',
      width: Math.max(12, ...shifts.map((s) => s.source.length), 6) + 4,
    },
  ];

  const numTable1Cols = table1Cols.length;
  const gapColIdx = numTable1Cols;
  const statCol1Idx = numTable1Cols + 1;
  const statCol2Idx = numTable1Cols + 2;

  const statRows = [
    { label: 'Total Hours Worked', val: stats.totalHoursFormatted },
    { label: 'Total Working Days', val: `${stats.totalDays} days` },
    { label: 'Total Completed Shifts', val: `${stats.totalShifts}` },
    { label: 'Average Shift Length', val: stats.averageShiftFormatted },
    { label: 'Longest Shift', val: stats.longestShiftFormatted },
  ];
  const locations = aggregateLocations(shifts);
  const totalRightRows = 1 + statRows.length + 1 + (locations.length > 0 ? 1 + locations.length : 0);

  let xml = `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
  <cols>`;

  // Table 1 columns
  table1Cols.forEach((col, idx) => {
    xml += `\n    <col min="${idx + 1}" max="${idx + 1}" width="${col.width}" customWidth="1"/>`;
  });

  // Table 2 (side-by-side summary statistics)
  xml += `\n    <col min="${gapColIdx + 1}" max="${gapColIdx + 1}" width="4" customWidth="1"/>`;
  xml += `\n    <col min="${statCol1Idx + 1}" max="${statCol1Idx + 1}" width="26" customWidth="1"/>`;
  xml += `\n    <col min="${statCol2Idx + 1}" max="${statCol2Idx + 1}" width="16" customWidth="1"/>`;

  xml += `\n  </cols>\n  <sheetData>`;

  // Row 1: Headers (Both Table 1 and Table 2 side-by-side)
  xml += `\n    <row r="1" ht="26" customHeight="1">`;
  table1Cols.forEach((col, idx) => {
    xml += `\n      <c r="${getColLetter(idx)}1" s="1" t="inlineStr"><is><t>${escapeXml(col.label)}</t></is></c>`;
  });
  xml += `\n      <c r="${getColLetter(statCol1Idx)}1" s="1" t="inlineStr"><is><t>SUMMARY STATISTIC</t></is></c>`;
  xml += `\n      <c r="${getColLetter(statCol2Idx)}1" s="1" t="inlineStr"><is><t>VALUE</t></is></c>`;
  xml += `\n    </row>`;

  // Data rows (rendered side-by-side)
  const numDataRows = Math.max(shifts.length + 1, totalRightRows);

  for (let i = 0; i < numDataRows; i++) {
    const rowNum = i + 2;
    xml += `\n    <row r="${rowNum}" ht="20" customHeight="1">`;

    // Left Table: shift row
    if (i < shifts.length) {
      const shift = shifts[i];
      let c = 0;
      xml += `\n      <c r="${getColLetter(c++)}${rowNum}" s="4" t="inlineStr"><is><t>${escapeXml(sanitizeFormulaCell(shift.date))}</t></is></c>`;
      xml += `\n      <c r="${getColLetter(c++)}${rowNum}" s="4" t="inlineStr"><is><t>${escapeXml(sanitizeFormulaCell(shift.startTimeLocal))}</t></is></c>`;
      xml += `\n      <c r="${getColLetter(c++)}${rowNum}" s="4" t="inlineStr"><is><t>${escapeXml(sanitizeFormulaCell(shift.endTimeLocal))}</t></is></c>`;
      xml += `\n      <c r="${getColLetter(c++)}${rowNum}" s="4" t="inlineStr"><is><t>${escapeXml(sanitizeFormulaCell(shift.durationFormatted))}</t></is></c>`;
      xml += `\n      <c r="${getColLetter(c++)}${rowNum}" s="3"><v>${shift.durationHoursDecimal.toFixed(2)}</v></c>`;
      xml += `\n      <c r="${getColLetter(c++)}${rowNum}" s="4" t="inlineStr"><is><t>${escapeXml(sanitizeFormulaCell(shift.location ?? 'remote'))}</t></is></c>`;
      xml += `\n      <c r="${getColLetter(c++)}${rowNum}" s="4" t="inlineStr"><is><t>${escapeXml(sanitizeFormulaCell(shift.source))}</t></is></c>`;
    } else if (i === shifts.length) {
      // Left Table: TOTAL row
      let c = 0;
      xml += `\n      <c r="${getColLetter(c++)}${rowNum}" s="2" t="inlineStr"><is><t>TOTAL</t></is></c>`;
      xml += `\n      <c r="${getColLetter(c++)}${rowNum}" s="2" t="inlineStr"><is><t>${shifts.length} Shifts</t></is></c>`;
      xml += `\n      <c r="${getColLetter(c++)}${rowNum}" s="2" t="inlineStr"><is><t>${stats.totalDays} Days</t></is></c>`;
      xml += `\n      <c r="${getColLetter(c++)}${rowNum}" s="2" t="inlineStr"><is><t>${escapeXml(sanitizeFormulaCell(stats.totalHoursFormatted))}</t></is></c>`;
      xml += `\n      <c r="${getColLetter(c++)}${rowNum}" s="5"><f>SUM(E2:E${shifts.length + 1})</f><v>${stats.totalHours.toFixed(2)}</v></c>`;
      c++;
      while (c < numTable1Cols) {
        xml += `\n      <c r="${getColLetter(c++)}${rowNum}" s="2" t="inlineStr"><is><t></t></is></c>`;
      }
    }

    // Right Table: side-by-side Summary Statistics & Location Breakdown
    if (i < statRows.length) {
      xml += `\n      <c r="${getColLetter(statCol1Idx)}${rowNum}" s="0" t="inlineStr"><is><t>${escapeXml(sanitizeFormulaCell(statRows[i].label))}</t></is></c>`;
      xml += `\n      <c r="${getColLetter(statCol2Idx)}${rowNum}" s="4" t="inlineStr"><is><t>${escapeXml(sanitizeFormulaCell(statRows[i].val))}</t></is></c>`;
    } else if (i === statRows.length + 1 && locations.length > 0) {
      xml += `\n      <c r="${getColLetter(statCol1Idx)}${rowNum}" s="1" t="inlineStr"><is><t>LOCATION BREAKDOWN</t></is></c>`;
      xml += `\n      <c r="${getColLetter(statCol2Idx)}${rowNum}" s="1" t="inlineStr"><is><t>HOURS</t></is></c>`;
    } else if (i >= statRows.length + 2 && i < statRows.length + 2 + locations.length) {
      const loc = locations[i - (statRows.length + 2)];
      xml += `\n      <c r="${getColLetter(statCol1Idx)}${rowNum}" s="0" t="inlineStr"><is><t>${escapeXml(sanitizeFormulaCell(loc.name))}</t></is></c>`;
      xml += `\n      <c r="${getColLetter(statCol2Idx)}${rowNum}" s="3"><v>${loc.hours.toFixed(2)}</v></c>`;
    }

    xml += `\n    </row>`;
  }

  xml += `\n  </sheetData>`;
  if (shifts.length > 0) {
    xml += `\n  <drawing r:id="rId1"/>`;
  }
  xml += `\n</worksheet>`;
  return xml;
}

// ==========================================
// 3. Pure JavaScript ZIP Builder (Store Method)
// ==========================================

const CRC_TABLE = new Uint32Array(256);
for (let n = 0; n < 256; n++) {
  let c = n;
  for (let k = 0; k < 8; k++) {
    c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
  }
  CRC_TABLE[n] = c >>> 0;
}

export function computeCrc32(data: Uint8Array): number {
  let crc = -1;
  for (let i = 0; i < data.length; i++) {
    crc = (crc >>> 8) ^ CRC_TABLE[(crc ^ data[i]) & 0xff];
  }
  return (crc ^ -1) >>> 0;
}

interface ZipEntry {
  path: string;
  data: Uint8Array;
}

export function createZipBuffer(entries: ZipEntry[]): Uint8Array {
  const encoder = new TextEncoder();
  const fileRecords: {
    pathBytes: Uint8Array;
    data: Uint8Array;
    crc: number;
    offset: number;
  }[] = [];

  let totalSize = 0;

  // Calculate local headers size
  for (const entry of entries) {
    const pathBytes = encoder.encode(entry.path);
    const crc = computeCrc32(entry.data);
    fileRecords.push({
      pathBytes,
      data: entry.data,
      crc,
      offset: totalSize,
    });
    // 30 bytes header + path length + data length
    totalSize += 30 + pathBytes.length + entry.data.length;
  }

  const centralDirStartOffset = totalSize;
  let centralDirSize = 0;

  // Calculate central directory size
  for (const record of fileRecords) {
    // 46 bytes header + path length
    centralDirSize += 46 + record.pathBytes.length;
  }

  // 22 bytes End of Central Directory
  totalSize += centralDirSize + 22;

  const buffer = new Uint8Array(totalSize);
  const view = new DataView(buffer.buffer);
  let pos = 0;

  // 1. Write Local File Headers & Data
  for (const record of fileRecords) {
    view.setUint32(pos, 0x04034b50, true); // Local header signature
    view.setUint16(pos + 4, 20, true); // Version needed to extract (2.0)
    view.setUint16(pos + 6, 0, true); // Flags
    view.setUint16(pos + 8, 0, true); // Compression: 0 = Store
    view.setUint16(pos + 10, 0, true); // Last mod time
    view.setUint16(pos + 12, 0, true); // Last mod date
    view.setUint32(pos + 14, record.crc, true); // CRC-32
    view.setUint32(pos + 18, record.data.length, true); // Compressed size
    view.setUint32(pos + 22, record.data.length, true); // Uncompressed size
    view.setUint16(pos + 26, record.pathBytes.length, true); // Filename length
    view.setUint16(pos + 28, 0, true); // Extra field length
    pos += 30;

    buffer.set(record.pathBytes, pos);
    pos += record.pathBytes.length;

    buffer.set(record.data, pos);
    pos += record.data.length;
  }

  // 2. Write Central Directory Headers
  for (const record of fileRecords) {
    view.setUint32(pos, 0x02014b50, true); // Central header signature
    view.setUint16(pos + 4, 20, true); // Version made by
    view.setUint16(pos + 6, 20, true); // Version needed to extract
    view.setUint16(pos + 8, 0, true); // Flags
    view.setUint16(pos + 10, 0, true); // Compression: 0 = Store
    view.setUint16(pos + 12, 0, true); // Last mod time
    view.setUint16(pos + 14, 0, true); // Last mod date
    view.setUint32(pos + 16, record.crc, true); // CRC-32
    view.setUint32(pos + 20, record.data.length, true); // Compressed size
    view.setUint32(pos + 24, record.data.length, true); // Uncompressed size
    view.setUint16(pos + 28, record.pathBytes.length, true); // Filename length
    view.setUint16(pos + 30, 0, true); // Extra field length
    view.setUint16(pos + 32, 0, true); // Comment length
    view.setUint16(pos + 34, 0, true); // Disk number start
    view.setUint16(pos + 36, 0, true); // Internal attributes
    view.setUint32(pos + 38, 0, true); // External attributes
    view.setUint32(pos + 42, record.offset, true); // Relative offset of local header
    pos += 46;

    buffer.set(record.pathBytes, pos);
    pos += record.pathBytes.length;
  }

  // 3. Write End of Central Directory Record (EOCD)
  view.setUint32(pos, 0x06054b50, true); // EOCD signature
  view.setUint16(pos + 4, 0, true); // Disk number
  view.setUint16(pos + 6, 0, true); // Disk with central directory
  view.setUint16(pos + 8, fileRecords.length, true); // Central entries on this disk
  view.setUint16(pos + 10, fileRecords.length, true); // Total central entries
  view.setUint32(pos + 12, centralDirSize, true); // Central directory size
  view.setUint32(pos + 16, centralDirStartOffset, true); // Central directory start offset
  view.setUint16(pos + 20, 0, true); // Comment length

  return buffer;
}

// ==========================================
// 4. Main Excel Generator Entry Point
// ==========================================

export function generateExcelWorkbook(
  events: EventRow[],
  request: GenerateReportRequestBody,
  dateFilter?: { startDay?: string; endDay?: string; monthString?: string }
): { buffer: Uint8Array; shifts: ShiftSummaryItem[]; stats: ReportStats } {
  let shifts = pairEventsIntoReportShifts(events);
  if (dateFilter?.monthString) {
    shifts = shifts.filter((s) => s.date.slice(0, 7) === dateFilter.monthString);
  } else if (dateFilter?.startDay && dateFilter?.endDay) {
    shifts = shifts.filter(
      (s) => s.date >= dateFilter.startDay! && s.date <= dateFilter.endDay!
    );
  }
  const stats = computeReportStats(shifts);

  const encoder = new TextEncoder();
  const hasCharts = shifts.length > 0;
  const locations = aggregateLocations(shifts);

  const entries: ZipEntry[] = [
    {
      path: '[Content_Types].xml',
      data: encoder.encode(buildContentTypesXml(hasCharts)),
    },
    {
      path: '_rels/.rels',
      data: encoder.encode(buildRelsXml()),
    },
    {
      path: 'xl/_rels/workbook.xml.rels',
      data: encoder.encode(buildWorkbookRelsXml()),
    },
    {
      path: 'xl/workbook.xml',
      data: encoder.encode(buildWorkbookXml('Work Hours')),
    },
    {
      path: 'xl/styles.xml',
      data: encoder.encode(buildStylesXml()),
    },
    {
      path: 'xl/worksheets/sheet1.xml',
      data: encoder.encode(buildWorksheetXml(shifts, stats, request.preset, request.options)),
    },
  ];

  if (hasCharts) {
    entries.push(
      {
        path: 'xl/worksheets/_rels/sheet1.xml.rels',
        data: encoder.encode(buildWorksheetRelsXml()),
      },
      {
        path: 'xl/drawings/drawing1.xml',
        data: encoder.encode(buildDrawingXml()),
      },
      {
        path: 'xl/drawings/_rels/drawing1.xml.rels',
        data: encoder.encode(buildDrawingRelsXml()),
      },
      {
        path: 'xl/charts/chart1.xml',
        data: encoder.encode(buildDailyHoursChartXml(shifts)),
      },
      {
        path: 'xl/charts/chart2.xml',
        data: encoder.encode(buildLocationChartXml(locations, 9)),
      }
    );
  }

  const zip = createZipBuffer(entries);
  return { buffer: zip, shifts, stats };
}
