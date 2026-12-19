// Package repositories 只做数据访问，不含业务规则。
package repositories

import "database/sql"

// nullableString 把 sql.NullString 转为领域层的 *string。
func nullableString(v sql.NullString) *string {
	if !v.Valid {
		return nil
	}
	s := v.String
	return &s
}

// boolToInt / intToBool 处理 SQLite 的 INTEGER 0/1 与 Go bool 映射。
func boolToInt(v bool) int {
	if v {
		return 1
	}
	return 0
}

func intToBool(v int64) bool { return v != 0 }
