// Package storage 实现 SHA-256 内容寻址的 blob 落盘与读取。
// 零丢失红线：本包只做字节搬运与哈希校验，不引入任何解码/转码/图像库。
package storage

import (
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"

	"backupserver/internal/utils"
)

// ErrChecksumMismatch 表示服务端对已落盘字节算出的 SHA-256 与登记值不符。
var ErrChecksumMismatch = errors.New("blob checksum mismatch")

// BlobStore 管理 staging 与最终 blob 两个目录。
type BlobStore struct {
	Root    string
	Staging string
}

// New 创建目录并返回句柄。
func New(root, staging string) (*BlobStore, error) {
	if err := os.MkdirAll(root, 0o755); err != nil {
		return nil, fmt.Errorf("create blob root: %w", err)
	}
	if err := os.MkdirAll(staging, 0o755); err != nil {
		return nil, fmt.Errorf("create staging root: %w", err)
	}
	return &BlobStore{Root: root, Staging: staging}, nil
}

// StagingPath 返回 tus 会话的临时分片文件路径。
func (s *BlobStore) StagingPath(tusID string) string {
	return filepath.Join(s.Staging, tusID+".part")
}

// RelativePath 返回入库的相对路径 blobs/<sha前2位>/<sha>.bin。
func RelativePath(sha string) string {
	return filepath.Join("blobs", sha[:2], sha+".bin")
}

// FinalPath 返回最终 blob 的绝对路径。
func (s *BlobStore) FinalPath(sha string) string {
	return filepath.Join(s.Root, sha[:2], sha+".bin")
}

// Append 在 offset 处写入 n 字节并截断尾部，保证分片文件长度精确。
func (s *BlobStore) Append(tusID string, offset, n int64, chunk io.Reader) error {
	f, err := os.OpenFile(s.StagingPath(tusID), os.O_WRONLY|os.O_CREATE, 0o600)
	if err != nil {
		return fmt.Errorf("open staging: %w", err)
	}
	defer f.Close()

	if _, err = f.Seek(offset, io.SeekStart); err != nil {
		return fmt.Errorf("seek staging: %w", err)
	}
	written, err := io.CopyN(f, chunk, n)
	if err != nil {
		return fmt.Errorf("write staging: %w", err)
	}
	if written != n {
		return fmt.Errorf("short write: got %d want %d", written, n)
	}
	if err = f.Truncate(offset + n); err != nil {
		return fmt.Errorf("truncate staging: %w", err)
	}
	return nil
}

// Promote 校验 staging 文件 SHA-256 后原子改名为最终 blob 路径。
// 若目标已存在（并发或重试），校验已有文件后删除 staging，视为幂等成功。
// 返回入库用相对路径。
func (s *BlobStore) Promote(tusID, sha string) (string, error) {
	src := s.StagingPath(tusID)
	f, err := os.Open(src)
	if err != nil {
		return "", fmt.Errorf("open staging for promote: %w", err)
	}
	got, hashErr := utils.SHA256Reader(f)
	f.Close()
	if hashErr != nil {
		return "", fmt.Errorf("hash staging: %w", hashErr)
	}
	if got != sha {
		return "", ErrChecksumMismatch
	}

	dst := s.FinalPath(sha)
	if err = os.MkdirAll(filepath.Dir(dst), 0o755); err != nil {
		return "", fmt.Errorf("create blob dir: %w", err)
	}

	if _, err = os.Stat(dst); err == nil {
		// 目标已存在：内容寻址保证同 sha 即同字节，直接清理 staging。
		if rmErr := os.Remove(src); rmErr != nil && !os.IsNotExist(rmErr) {
			return "", fmt.Errorf("remove staging: %w", rmErr)
		}
		return RelativePath(sha), nil
	}
	if !os.IsNotExist(err) {
		return "", fmt.Errorf("stat blob: %w", err)
	}

	if err = os.Rename(src, dst); err != nil {
		// 并发窗口：另一个进程刚创建同名文件，重新校验即可。
		if _, statErr := os.Stat(dst); statErr == nil {
			_ = os.Remove(src)
			return RelativePath(sha), nil
		}
		return "", fmt.Errorf("promote blob: %w", err)
	}
	return RelativePath(sha), nil
}

// Open 打开最终 blob，返回文件句柄与文件实际字节数。调用方负责 Close。
func (s *BlobStore) Open(sha string) (*os.File, int64, error) {
	f, err := os.Open(s.FinalPath(sha))
	if err != nil {
		return nil, 0, err
	}
	info, err := f.Stat()
	if err != nil {
		f.Close()
		return nil, 0, err
	}
	return f, info.Size(), nil
}

// Exists 用于登记时的秒传判重。
func (s *BlobStore) Exists(sha string) bool {
	_, err := os.Stat(s.FinalPath(sha))
	return err == nil
}

// RemoveStaging 清理会话残留（过期/取消上传）。
func (s *BlobStore) RemoveStaging(tusID string) error {
	err := os.Remove(s.StagingPath(tusID))
	if os.IsNotExist(err) {
		return nil
	}
	return err
}
