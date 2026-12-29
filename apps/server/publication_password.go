package main

import (
	"crypto/pbkdf2"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"strings"
	"unicode/utf8"
)

const (
	publicSaltBytes  = 16
	publicIterations = 600_000
)

func validatePublicPassword(value string) bool {
	return len(value) <= 256 && utf8.ValidString(value) && strings.TrimSpace(value) != ""
}

func hashPublicPassword(value string) ([]byte, error) {
	if !validatePublicPassword(value) {
		return nil, errInvalid
	}
	var salt [publicSaltBytes]byte
	rand.Read(salt[:])
	key, err := pbkdf2.Key(sha256.New, value, salt[:], publicIterations, sha256.Size)
	if err != nil {
		return nil, err
	}
	return append(salt[:], key...), nil
}

func verifyPublicPassword(stored []byte, value string) bool {
	if len(stored) != publicSaltBytes+sha256.Size || !validatePublicPassword(value) {
		return false
	}
	key, err := pbkdf2.Key(sha256.New, value, stored[:publicSaltBytes], publicIterations, sha256.Size)
	return err == nil && subtle.ConstantTimeCompare(key, stored[publicSaltBytes:]) == 1
}
