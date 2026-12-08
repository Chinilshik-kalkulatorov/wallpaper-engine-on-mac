// Scene-host frame transport, protocol v1: how IOSurface Mach ports travel from a scene host to its
// client. Plain C so that a C or C++ engine host can compile this file as it is.
//
// The client owns a receive right registered under a unique name in its bootstrap namespace
// ("rendezvous"). The host is started with that name on its command line, looks the name up and
// sends ONE Mach message per surface pool. The message layout is fixed and documented in the
// package README ("Surface message"); the functions below build and parse exactly that layout.
#ifndef DG_TRANSPORT_H
#define DG_TRANSPORT_H

#include <mach/mach.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// msgh_id of the surface message: the ASCII bytes "DGS1".
#define DG_SURFACE_MSG_ID 0x44475331
/// Most surfaces one message may carry.
#define DG_MAX_SURFACES 16
/// Version number carried in the payload.
#define DG_TRANSPORT_VERSION 1

/// The fixed-size data that follows the port descriptors. All fields are 32-bit unsigned integers in
/// host byte order (both ends run on the same machine).
typedef struct {
    uint32_t version;     // DG_TRANSPORT_VERSION
    uint32_t generation;  // matches "generation" of the JSON "surfaces" event
    uint32_t count;       // number of port descriptors in this message
    uint32_t width;       // pixels
    uint32_t height;      // pixels
} dg_surface_payload_t;

/// Client: registers `name` in the bootstrap namespace of this process and returns the receive
/// right. `name` must be shorter than 128 bytes.
kern_return_t dg_rendezvous_check_in(const char *name, mach_port_t *receive_right_out);

/// Client: gives the receive right back (the name disappears from the bootstrap namespace).
void dg_rendezvous_close(mach_port_t receive_right);

/// Host: looks `name` up and sends `count` send rights (as made by IOSurfaceCreateMachPort) in one
/// message. The rights are copied: the caller still owns its own rights afterwards and must
/// release them with mach_port_deallocate. Fails with MACH_SEND_TIMED_OUT after `timeout_ms`.
kern_return_t dg_rendezvous_send(const char *name, const mach_port_t *surface_ports, uint32_t count,
                                 uint32_t generation, uint32_t width, uint32_t height,
                                 uint32_t timeout_ms);

/// Client: waits up to `timeout_ms` for one surface message. On success `ports_out` (room for
/// DG_MAX_SURFACES names) holds `payload_out->count` send rights that the caller owns, and
/// `sender_pid_out` holds the process id of the sender taken from the kernel-supplied audit
/// trailer. A message that is not a well-formed surface message is destroyed (its rights are
/// released) and KERN_INVALID_ARGUMENT is returned. A timeout returns MACH_RCV_TIMED_OUT.
kern_return_t dg_rendezvous_receive(mach_port_t receive_right, uint32_t timeout_ms,
                                    mach_port_t *ports_out, dg_surface_payload_t *payload_out,
                                    int32_t *sender_pid_out);

/// Releases one send right of this task.
void dg_port_release(mach_port_t send_right);

/// Counts the port names of this task by right type, for leak accounting.
/// Returns 0 on success.
int dg_port_counts(uint32_t *send_out, uint32_t *receive_out, uint32_t *send_once_out,
                   uint32_t *dead_out, uint32_t *total_out);

/// Human-readable text for a kern_return_t or bootstrap error.
const char *dg_error_string(kern_return_t code);

#ifdef __cplusplus
}
#endif

#endif
