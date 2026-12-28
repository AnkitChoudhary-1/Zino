package social

import (
	"context"
	"errors"
	"time"

	"github.com/jackc/pgx/v5"
)

type deliveryKey struct{}
type delivery struct{ requestID, destination string }

func (s *Service) PruneReceipts(ctx context.Context) error {
	_, err := s.DB.Exec(ctx, `DELETE FROM delivery_receipts WHERE created_at < now() - interval '7 days'`)
	return err
}

var ErrDeliveryConflict = errors.New("invalid or reused delivery ID")

// Delivered signals a successful earlier commit. It short-circuits creation
// and notification dispatch, including when two retries race one another.
type Delivered struct{ ID string }

func (d *Delivered) Error() string { return "request already delivered" }

type receiptReader interface {
	QueryRow(context.Context, string, ...any) pgx.Row
}

func (d delivery) check(ctx context.Context, db receiptReader, user string) error {
	var destination, id string
	err := db.QueryRow(ctx, `SELECT destination, resource_id FROM delivery_receipts
        WHERE user_id=$1 AND request_id=$2`, user, d.requestID).Scan(&destination, &id)
	if err != nil {
		return err
	}
	if d.destination != destination {
		return ErrDeliveryConflict
	}
	return &Delivered{ID: id}
}

// WithDelivery checks committed requests before processing large uploads.
func (s *Service) WithDelivery(ctx context.Context, user, requestID, destination string) (context.Context, error) {
	if !validUUID(requestID) {
		return ctx, ErrDeliveryConflict
	}
	d := delivery{requestID, destination}
	checkCtx, cancel := context.WithTimeout(ctx, 5*time.Second)
	defer cancel()
	if err := d.check(checkCtx, s.DB, user); !errors.Is(err, pgx.ErrNoRows) {
		return ctx, err
	}
	return context.WithValue(ctx, deliveryKey{}, d), nil
}

// Record the receipt in the same transaction as the item. A competing insert
// waits for the first transaction and then rolls back its own provisional item.
func recordDelivery(ctx context.Context, tx pgx.Tx, user, id string) error {
	d, keyed := ctx.Value(deliveryKey{}).(delivery)
	if !keyed {
		return nil
	}
	tag, err := tx.Exec(ctx, `INSERT INTO delivery_receipts(user_id, request_id, destination, resource_id)
        VALUES ($1,$2,$3,$4) ON CONFLICT DO NOTHING`, user, d.requestID, d.destination, id)
	if err != nil || tag.RowsAffected() == 1 {
		return err
	}
	return d.check(ctx, tx, user)
}
