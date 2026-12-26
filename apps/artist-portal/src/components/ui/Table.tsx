import type { ReactNode } from "react";

export interface Column<Row> {
  key: string;
  header: ReactNode;
  /** Cell renderer. */
  render: (row: Row) => ReactNode;
  /** Right-align numeric columns. */
  align?: "left" | "right";
  /** Hide on narrow viewports. */
  optional?: boolean;
}

export interface DataTableProps<Row> {
  columns: Array<Column<Row>>;
  rows: Row[];
  rowKey: (row: Row, index: number) => string;
  caption?: ReactNode;
  /** Shown when `rows` is empty. */
  empty?: ReactNode;
}

function cx(...parts: Array<string | false | undefined>): string {
  return parts.filter(Boolean).join(" ");
}

/**
 * A simple, accessible data table the build agents reuse for song lists,
 * campaign tracklists and analytics breakdowns. Presentational only — all data
 * comes from the server (SPEC §16).
 */
export function DataTable<Row>({ columns, rows, rowKey, caption, empty }: DataTableProps<Row>) {
  if (rows.length === 0) {
    return <div className="empty">{empty ?? "Nothing here yet."}</div>;
  }
  return (
    <div className="table-wrap">
      <table className="table">
        {caption && <caption className="table__caption">{caption}</caption>}
        <thead>
          <tr>
            {columns.map((col) => (
              <th
                key={col.key}
                scope="col"
                className={cx(col.align === "right" && "right", col.optional && "optional")}
              >
                {col.header}
              </th>
            ))}
          </tr>
        </thead>
        <tbody>
          {rows.map((row, i) => (
            <tr key={rowKey(row, i)}>
              {columns.map((col) => (
                <td
                  key={col.key}
                  className={cx(col.align === "right" && "right", col.optional && "optional")}
                >
                  {col.render(row)}
                </td>
              ))}
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}
