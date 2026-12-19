package services

import (
	"fmt"
	"strconv"
	"strings"
)

// RangeSpec 是单段 HTTP Range 的解析结果，End 为闭区间端点。
type RangeSpec struct {
	Start        int64
	End          int64
	Length       int64
	ContentRange string
}

// ParseRange 解析 Range 头，支持 bytes=start-end / bytes=start- / bytes=-suffix。
// 多段（含逗号）按 openapi 约定忽略并退回全量 200；格式非法或越界返回 unsatisfiable=true。
func ParseRange(header string, total int64) (spec *RangeSpec, unsatisfiable bool) {
	if header == "" || total <= 0 {
		return nil, header != "" && total <= 0
	}
	if !strings.HasPrefix(header, "bytes=") {
		return nil, true
	}
	value := strings.TrimPrefix(header, "bytes=")
	if strings.Contains(value, ",") {
		// 多段不拆分，按整文件 200 处理。
		return nil, false
	}
	value = strings.TrimSpace(value)
	if value == "" {
		return nil, true
	}

	var start, end int64
	if strings.HasPrefix(value, "-") {
		suffix, err := strconv.ParseInt(value[1:], 10, 64)
		if err != nil || suffix <= 0 {
			return nil, true
		}
		if suffix >= total {
			start, end = 0, total-1
		} else {
			start, end = total-suffix, total-1
		}
	} else {
		parts := strings.SplitN(value, "-", 2)
		if len(parts) != 2 {
			return nil, true
		}
		parsedStart, err := strconv.ParseInt(strings.TrimSpace(parts[0]), 10, 64)
		if err != nil || parsedStart < 0 {
			return nil, true
		}
		start = parsedStart
		if strings.TrimSpace(parts[1]) == "" {
			end = total - 1
		} else {
			parsedEnd, err := strconv.ParseInt(strings.TrimSpace(parts[1]), 10, 64)
			if err != nil {
				return nil, true
			}
			end = parsedEnd
		}
	}

	// RFC 9110 / openapi.yaml：last-byte-pos 大于或等于表示长度时，
	// 区间解释为到表示末尾，即把 end 收敛到 total-1；只有 start 越界才 416。
	if end >= total {
		end = total - 1
	}
	if start > end || start >= total {
		return nil, true
	}
	return &RangeSpec{
		Start:        start,
		End:          end,
		Length:       end - start + 1,
		ContentRange: fmt.Sprintf("bytes %d-%d/%d", start, end, total),
	}, false
}
