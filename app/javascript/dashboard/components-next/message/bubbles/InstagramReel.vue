<script setup>
import { computed } from 'vue';
import { useI18n } from 'vue-i18n';
import {
  getInstagramEmbedUrl,
  isInstagramPageUrl,
} from 'dashboard/helper/instagramReel';
import Icon from 'next/icon/Icon.vue';
import BaseBubble from './Base.vue';
import VideoBubble from './Video.vue';
import { useMessageContext } from '../provider.js';

const emit = defineEmits(['error']);
const { attachments } = useMessageContext();
const { t } = useI18n();

const reelUrl = computed(() => attachments.value[0]?.dataUrl);
const isPage = computed(() => isInstagramPageUrl(reelUrl.value));
const embedUrl = computed(() => getInstagramEmbedUrl(reelUrl.value));
</script>

<template>
  <BaseBubble
    v-if="isPage"
    class="overflow-hidden p-3"
    data-bubble-name="ig-reel"
  >
    <iframe
      v-if="embedUrl"
      class="mb-2 w-80 max-w-full h-[32rem] max-h-[60vh] border-0 rounded-lg bg-white"
      :title="t('CHAT_LIST.ATTACHMENTS.ig_reel.CONTENT')"
      :src="embedUrl"
      loading="lazy"
      referrerpolicy="no-referrer"
      sandbox="allow-scripts allow-same-origin allow-popups allow-popups-to-escape-sandbox"
      allow="encrypted-media; picture-in-picture; fullscreen"
      allowfullscreen
    />
    <a
      :href="reelUrl"
      target="_blank"
      rel="noopener noreferrer"
      class="flex items-center gap-1 text-sm text-n-blue-11 hover:underline"
    >
      <Icon icon="i-lucide-instagram" class="size-4" />
      {{ t('COMPONENTS.FILE_BUBBLE.OPEN_IN_INSTAGRAM') }}
    </a>
  </BaseBubble>
  <VideoBubble v-else-if="reelUrl" @error="emit('error')" />
  <BaseBubble v-else class="p-3" data-bubble-name="ig-reel">
    <div class="flex items-center gap-1 text-n-slate-11">
      <Icon icon="i-lucide-circle-off" />
      <p class="mb-0">
        {{ t('COMPONENTS.FILE_BUBBLE.INSTAGRAM_REEL_UNAVAILABLE') }}
      </p>
    </div>
  </BaseBubble>
</template>
