// SPDX-License-Identifier: GPL-2.0
/*
 * Livepatch for CVE-2026-99362 (NFS2ROOT) on TrueNAS 25.10.8
 * (6.12.113-production+truenas).
 *
 * Upstream fix: 35ff1a7a7e38 "nfsd: preflight SEQUENCE replies before
 * accepting a slot" (6.12.y: 1a5a227bca6a). It adds, in nfsd4_sequence(),
 * right before xdr_restrict_buflen(xdr, maxlen):
 *
 *	respsize = nfsd4_max_reply(rqstp, &args->ops[0]);
 *	if (!nfsd4_last_compound_op(rqstp))
 *		respsize += COMPOUND_ERR_SLACK_SPACE;
 *	if (xdr->buf->len + respsize > maxlen)
 *		goto out_put_session;
 *
 * and a failing xdr_restrict_buflen() takes the same out_put_session path.
 * nfsd4_sequence() is the only caller of xdr_restrict_buflen() in the
 * kernel, so this module replaces xdr_restrict_buflen() in sunrpc with the
 * original body plus that preflight. The replacement touches only struct
 * fields, so it needs no klp relocations into nfsd.
 */
#include <linux/module.h>
#include <linux/kernel.h>
#include <linux/livepatch.h>
#include <linux/sunrpc/svc.h>
#include <linux/sunrpc/xdr.h>

#include "xdr4.h"
#include "nfsd.h"

/* nfsd4_sequence_rsize() in fs/nfsd/nfs4proc.c; op_encode_hdr_size is 2 there. */
#define NFSD4_OP_ENCODE_HDR_SIZE	2
#define NFSD4_SEQUENCE_RSIZE \
	((NFSD4_OP_ENCODE_HDR_SIZE + XDR_QUADLEN(NFS4_MAX_SESSIONID_LEN) + 5) * \
	 sizeof(__be32))

static bool nfs2root_sequence_reply_overflows(struct xdr_stream *xdr,
					      int newbuflen)
{
	struct svc_rqst *rqstp = container_of(xdr, struct svc_rqst, rq_res_stream);
	struct nfsd4_compoundres *resp = rqstp->rq_resp;
	struct nfsd4_compoundargs *args = rqstp->rq_argp;
	u32 respsize = NFSD4_SEQUENCE_RSIZE;

	/*
	 * nfsd4_proc_compound() points resp->xdr at rq_res_stream. This only
	 * filters svc_rqst users other than NFSv4 COMPOUND; klp-load.sh pins
	 * the sunrpc/nfsd builds so xdr is always embedded in an svc_rqst.
	 */
	if (!resp || !args || resp->xdr != xdr)
		return false;
	if (args->opcnt == 0 || args->ops[0].opnum != OP_SEQUENCE)
		return false;

	if (args->opcnt != resp->opcnt)
		respsize += COMPOUND_ERR_SLACK_SPACE;

	return (u64)xdr->buf->len + respsize > (u64)newbuflen;
}

/* Body is net/sunrpc/xdr.c:xdr_restrict_buflen() at TS-25.10.8 plus the preflight. */
static int livepatch_xdr_restrict_buflen(struct xdr_stream *xdr, int newbuflen)
{
	struct xdr_buf *buf = xdr->buf;
	int left_in_this_buf = (void *)xdr->end - (void *)xdr->p;
	int end_offset = buf->len + left_in_this_buf;

	if (newbuflen < 0 || newbuflen < buf->len)
		return -1;
	if (nfs2root_sequence_reply_overflows(xdr, newbuflen)) {
		pr_warn_ratelimited("nfs2root: refused SEQUENCE reply that does not fit the negotiated cache (len=%u max=%d)\n",
				    buf->len, newbuflen);
		return -1;
	}
	if (newbuflen > buf->buflen)
		return 0;
	if (newbuflen < end_offset)
		xdr->end = (void *)xdr->end + newbuflen - end_offset;
	buf->buflen = newbuflen;
	return 0;
}

static struct klp_func funcs[] = {
	{
		.old_name = "xdr_restrict_buflen",
		.new_func = livepatch_xdr_restrict_buflen,
	}, { }
};

static struct klp_object objs[] = {
	{
		.name = "sunrpc",
		.funcs = funcs,
	}, { }
};

static struct klp_patch patch = {
	.mod = THIS_MODULE,
	.objs = objs,
};

static int __init livepatch_nfs2root_init(void)
{
	return klp_enable_patch(&patch);
}

static void __exit livepatch_nfs2root_exit(void)
{
}

module_init(livepatch_nfs2root_init);
module_exit(livepatch_nfs2root_exit);
MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("Livepatch for CVE-2026-99362 (nfsd SEQUENCE reply cache overflow)");
MODULE_INFO(livepatch, "Y");
