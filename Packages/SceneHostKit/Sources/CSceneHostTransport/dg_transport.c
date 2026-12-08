// Scene-host frame transport, protocol v1. See include/dg_transport.h and the package README.
#include "dg_transport.h"

#include <bsm/libbsm.h>
#include <mach/mach_error.h>
#include <servers/bootstrap.h>
#include <stdlib.h>
#include <string.h>

// The message as it is sent: header, body, `count` port descriptors, payload.
// Mach message structures are packed to 4 bytes, so there is no padding between the parts:
//   offset 0                 mach_msg_header_t      24 bytes
//   offset 24                mach_msg_body_t         4 bytes (msgh_descriptor_count = count)
//   offset 28                count x mach_msg_port_descriptor_t, 12 bytes each
//   offset 28 + 12 * count   dg_surface_payload_t   20 bytes
#pragma pack(push, 4)
typedef struct {
    mach_msg_header_t header;
    mach_msg_body_t body;
    mach_msg_port_descriptor_t ports[DG_MAX_SURFACES];
    dg_surface_payload_t payload_space;      // real position depends on the descriptor count
} dg_send_buffer_t;

typedef struct {
    dg_send_buffer_t message;
    mach_msg_audit_trailer_t trailer;
    uint8_t slack[64];
} dg_receive_buffer_t;
#pragma pack(pop)

static mach_msg_size_t dg_message_size(uint32_t count) {
    return (mach_msg_size_t)(sizeof(mach_msg_header_t) + sizeof(mach_msg_body_t)
                             + count * sizeof(mach_msg_port_descriptor_t)
                             + sizeof(dg_surface_payload_t));
}

kern_return_t dg_rendezvous_check_in(const char *name, mach_port_t *receive_right_out) {
    if (name == NULL || receive_right_out == NULL || strlen(name) >= sizeof(name_t)) {
        return KERN_INVALID_ARGUMENT;
    }
    name_t service;
    memset(service, 0, sizeof(service));
    strlcpy(service, name, sizeof(service));
    *receive_right_out = MACH_PORT_NULL;
    return bootstrap_check_in(bootstrap_port, service, receive_right_out);
}

void dg_rendezvous_close(mach_port_t receive_right) {
    if (MACH_PORT_VALID(receive_right)) {
        mach_port_mod_refs(mach_task_self(), receive_right, MACH_PORT_RIGHT_RECEIVE, -1);
    }
}

kern_return_t dg_rendezvous_send(const char *name, const mach_port_t *surface_ports, uint32_t count,
                                 uint32_t generation, uint32_t width, uint32_t height,
                                 uint32_t timeout_ms) {
    if (name == NULL || surface_ports == NULL || count == 0 || count > DG_MAX_SURFACES
        || strlen(name) >= sizeof(name_t)) {
        return KERN_INVALID_ARGUMENT;
    }
    for (uint32_t i = 0; i < count; i++) {
        if (!MACH_PORT_VALID(surface_ports[i])) return KERN_INVALID_ARGUMENT;
    }
    name_t service;
    memset(service, 0, sizeof(service));
    strlcpy(service, name, sizeof(service));
    mach_port_t destination = MACH_PORT_NULL;
    kern_return_t result = bootstrap_look_up(bootstrap_port, service, &destination);
    if (result != KERN_SUCCESS) return result;

    dg_send_buffer_t buffer;
    memset(&buffer, 0, sizeof(buffer));
    buffer.header.msgh_bits = MACH_MSGH_BITS_COMPLEX | MACH_MSGH_BITS(MACH_MSG_TYPE_COPY_SEND, 0);
    buffer.header.msgh_size = dg_message_size(count);
    buffer.header.msgh_remote_port = destination;
    buffer.header.msgh_local_port = MACH_PORT_NULL;
    buffer.header.msgh_id = DG_SURFACE_MSG_ID;
    buffer.body.msgh_descriptor_count = count;
    for (uint32_t i = 0; i < count; i++) {
        buffer.ports[i].name = surface_ports[i];
        buffer.ports[i].disposition = MACH_MSG_TYPE_COPY_SEND;
        buffer.ports[i].type = MACH_MSG_PORT_DESCRIPTOR;
    }
    dg_surface_payload_t payload = { DG_TRANSPORT_VERSION, generation, count, width, height };
    memcpy((uint8_t *)&buffer.ports[0] + count * sizeof(mach_msg_port_descriptor_t), &payload, sizeof(payload));

    result = mach_msg(&buffer.header, MACH_SEND_MSG | MACH_SEND_TIMEOUT, buffer.header.msgh_size, 0,
                      MACH_PORT_NULL, timeout_ms, MACH_PORT_NULL);
    // COPY_SEND left our own send right to the service in place, whether or not the send worked.
    mach_port_deallocate(mach_task_self(), destination);
    return result;
}

kern_return_t dg_rendezvous_receive(mach_port_t receive_right, uint32_t timeout_ms,
                                    mach_port_t *ports_out, dg_surface_payload_t *payload_out,
                                    int32_t *sender_pid_out) {
    if (!MACH_PORT_VALID(receive_right) || ports_out == NULL || payload_out == NULL) {
        return KERN_INVALID_ARGUMENT;
    }
    dg_receive_buffer_t buffer;
    memset(&buffer, 0, sizeof(buffer));
    mach_msg_option_t options = MACH_RCV_MSG | MACH_RCV_TIMEOUT | MACH_RCV_LARGE
        | MACH_RCV_TRAILER_TYPE(MACH_MSG_TRAILER_FORMAT_0)
        | MACH_RCV_TRAILER_ELEMENTS(MACH_RCV_TRAILER_AUDIT);
    kern_return_t result = mach_msg(&buffer.message.header, options, 0, sizeof(buffer), receive_right,
                                    timeout_ms, MACH_PORT_NULL);
    if (result == MACH_RCV_TOO_LARGE) {
        // Not one of ours: take it off the queue into a big enough buffer and destroy it, so its
        // rights do not stay queued for ever.
        mach_msg_size_t needed = buffer.message.header.msgh_size + (mach_msg_size_t)sizeof(mach_msg_audit_trailer_t) + 64;
        mach_msg_header_t *big = calloc(1, needed);
        if (big != NULL) {
            if (mach_msg(big, MACH_RCV_MSG | MACH_RCV_TIMEOUT, 0, needed, receive_right, 0, MACH_PORT_NULL) == KERN_SUCCESS) {
                mach_msg_destroy(big);
            }
            free(big);
        }
        return KERN_INVALID_ARGUMENT;
    }
    if (result != KERN_SUCCESS) return result;

    mach_msg_header_t *header = &buffer.message.header;
    uint32_t count = 0;
    int well_formed = (header->msgh_id == DG_SURFACE_MSG_ID)
        && (header->msgh_bits & MACH_MSGH_BITS_COMPLEX) != 0;
    if (well_formed) {
        count = buffer.message.body.msgh_descriptor_count;
        well_formed = count >= 1 && count <= DG_MAX_SURFACES && header->msgh_size == dg_message_size(count);
    }
    if (well_formed) {
        for (uint32_t i = 0; i < count; i++) {
            const mach_msg_port_descriptor_t *descriptor = &buffer.message.ports[i];
            if (descriptor->type != MACH_MSG_PORT_DESCRIPTOR
                || descriptor->disposition != MACH_MSG_TYPE_PORT_SEND
                || !MACH_PORT_VALID(descriptor->name)) {
                well_formed = 0;
            }
        }
    }
    dg_surface_payload_t payload;
    memset(&payload, 0, sizeof(payload));
    if (well_formed) {
        memcpy(&payload, (uint8_t *)&buffer.message.ports[0] + count * sizeof(mach_msg_port_descriptor_t), sizeof(payload));
        well_formed = payload.version == DG_TRANSPORT_VERSION && payload.count == count;
    }
    if (!well_formed) {
        mach_msg_destroy(header);
        return KERN_INVALID_ARGUMENT;
    }

    if (sender_pid_out != NULL) {
        // The trailer follows the message, rounded up to a multiple of four bytes.
        const mach_msg_audit_trailer_t *trailer =
            (const mach_msg_audit_trailer_t *)((const uint8_t *)header + round_msg(header->msgh_size));
        *sender_pid_out = -1;
        if (trailer->msgh_trailer_size >= sizeof(mach_msg_audit_trailer_t)) {
            *sender_pid_out = (int32_t)audit_token_to_pid(trailer->msgh_audit);
        }
    }
    for (uint32_t i = 0; i < count; i++) ports_out[i] = buffer.message.ports[i].name;
    for (uint32_t i = count; i < DG_MAX_SURFACES; i++) ports_out[i] = MACH_PORT_NULL;
    *payload_out = payload;
    // A reply port is never expected; if one came along, drop it.
    if (MACH_PORT_VALID(header->msgh_remote_port)) {
        mach_port_deallocate(mach_task_self(), header->msgh_remote_port);
    }
    return KERN_SUCCESS;
}

void dg_port_release(mach_port_t send_right) {
    if (MACH_PORT_VALID(send_right)) mach_port_deallocate(mach_task_self(), send_right);
}

int dg_port_counts(uint32_t *send_out, uint32_t *receive_out, uint32_t *send_once_out,
                   uint32_t *dead_out, uint32_t *total_out) {
    mach_port_name_array_t names = NULL;
    mach_port_type_array_t types = NULL;
    mach_msg_type_number_t name_count = 0, type_count = 0;
    kern_return_t result = mach_port_names(mach_task_self(), &names, &name_count, &types, &type_count);
    if (result != KERN_SUCCESS) return (int)result;
    uint32_t send = 0, receive = 0, once = 0, dead = 0;
    for (mach_msg_type_number_t i = 0; i < type_count; i++) {
        if (types[i] & MACH_PORT_TYPE_SEND) send++;
        if (types[i] & MACH_PORT_TYPE_RECEIVE) receive++;
        if (types[i] & MACH_PORT_TYPE_SEND_ONCE) once++;
        if (types[i] & MACH_PORT_TYPE_DEAD_NAME) dead++;
    }
    if (send_out) *send_out = send;
    if (receive_out) *receive_out = receive;
    if (send_once_out) *send_once_out = once;
    if (dead_out) *dead_out = dead;
    if (total_out) *total_out = (uint32_t)name_count;
    vm_deallocate(mach_task_self(), (vm_address_t)names, name_count * sizeof(mach_port_name_t));
    vm_deallocate(mach_task_self(), (vm_address_t)types, type_count * sizeof(mach_port_type_t));
    return 0;
}

const char *dg_error_string(kern_return_t code) {
    switch (code) {
        case BOOTSTRAP_NOT_PRIVILEGED: return "bootstrap: not privileged";
        case BOOTSTRAP_NAME_IN_USE: return "bootstrap: name in use";
        case BOOTSTRAP_UNKNOWN_SERVICE: return "bootstrap: unknown service";
        case BOOTSTRAP_SERVICE_ACTIVE: return "bootstrap: service active";
        case BOOTSTRAP_BAD_COUNT: return "bootstrap: bad count";
        case BOOTSTRAP_NO_MEMORY: return "bootstrap: no memory";
        case BOOTSTRAP_NO_CHILDREN: return "bootstrap: no children";
        default: return mach_error_string(code);
    }
}
